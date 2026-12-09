# Local OCR build dependencies

The Xcode `STra` target builds and embeds its complete Apple Silicon OCR engine. Downloading this repository is sufficient; no parent workspace, prebuilt STra.app, Homebrew installation, Python environment or publisher certificate is used by the dependency build.

Validated toolchain: Xcode 27.2 on Apple Silicon. Other Xcode versions have not been verified in this change.

Build-host requirements differ from the app's deployment target. [Xcode 27.2 requires macOS 26.6 or later](https://developer.apple.com/xcode/system-requirements). The Swift app references `LanguageAvailability.init(preferredStrategy:)`, introduced in the macOS 26.4 SDK, so its build needs an SDK containing that API. The call has a runtime availability check and an older-system fallback; it does not raise the macOS 14 deployment target. Source/SDK and binary checks support that target, but functional testing on macOS 14, 15, and 26 remains pending; the current build was verified on macOS 27.2.1.

Prerequisites are a complete Xcode installation with its command-line tools selected, acceptance of the Xcode license, and network access for the first build. The first build downloads several hundred MB of locked archives and compiles native libraries, so it can take several minutes; later builds reuse the cache. The deployment target is macOS 14. The pinned ONNX Runtime package contains a macOS arm64 runtime, so the complete dual-engine target currently supports Apple Silicon. Intel builds are not supported by this dependency set.

From the repository directory:

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO build
```

The project defaults to Xcode's normal local ad-hoc signing, including embedded libraries; no developer team is selected. The explicit signing overrides in the command above express that same default. They do not require the project's publisher certificate. Distribution signing, packaging and publishing remain outside this repository.

## Locked inputs

`dependencies.lock` records the exact version or source revision, HTTPS URL and SHA-256 of every downloaded input:

| Input | Version / source |
| --- | --- |
| CMake | 4.2.3, official macOS universal binary |
| OpenCV core and imgproc | 4.13.0, compiled from source |
| Leptonica | 1.85.0, compiled from source |
| Tesseract OSD | 5.5.1, compiled from source |
| ONNX Runtime CPU / CoreML | 1.31.1, Microsoft.ML.OnnxRuntime on official NuGet; includes native headers and macOS runtime |
| PP-OCRv6 Small detection | PaddlePaddle model revision `28fe5895c24fd108c19eb3e8479f4ab385fbfc62` |
| PP-OCRv6 Small recognition | PaddlePaddle model revision `b8f84f0b80c529de40b4fbb3544b84fa7233a513` |
| Tesseract OSD trained data | tessdata_fast revision `139ff127aaee3cb0270fd29411fec75d610d728c` |

The build downloads the ONNX bundles from Paddle's official BOS host and verifies both the archive SHA-256 and the extracted model SHA-256. The extracted model bytes match the model revisions listed above, without requiring a Hugging Face connection.

The checked-in `characters.json` is the recognition alphabet derived from `PostProcess.character_dict` in the recognition model's `inference.yml`, with a leading blank token and trailing space token. `models.sha256` pins all four final model data files. Model weights and runtime binaries are downloaded, not committed.

The ONNX Runtime GitHub download used by the old workspace tooling currently returns 404; the official NuGet package provides both the C++ headers and the runtime without requiring .NET to be installed. See the [ONNX Runtime C++ builds documentation](https://onnxruntime.ai/docs/get-started/with-cpp.html) and the [pinned Microsoft package](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.31.1).

## Xcode integration and caching

The `Build OCR Dependencies` phase invokes `build-ocr.sh`. It verifies downloaded archives, compiles the native implementation and its static dependencies, then produces two libraries and a `LocalOCR` resource folder. Normal Xcode copy phases embed the libraries with `CodeSignOnCopy` and copy model data and six license/notice files into the application.

Downloads and dependency build outputs live in the selected DerivedData directory's `SourcePackages/LocalOCR/`. No cache, `dist/` folder or release workflow is created inside this repository. The outer workspace may set the `STRA_OCR_CACHE` Xcode build setting to share downloads and compiled dependencies between its Debug, Release and DMG builds. The prepared payload is cached by source contents, dependency locks, architecture and Xcode toolchain; it is reused only when its file checksums pass. A warm build can run offline. Changing inputs rebuilds the payload; failed downloads, bad checksums and compilation errors fail the Xcode build.

The app-hosted `testBundledLocalOCRRecognizesTextWithoutVision` test loads the bundled library and recognizes a generated sentence with the local engine alone. It fails if native libraries or models were omitted, even if the Swift app still compiles or Vision remains available.
