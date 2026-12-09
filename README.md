# STra

[English](README.md) · [简体中文](README.zh-CN.md)

STra is a native macOS menu bar app for word lookup and translation, designed for simplicity and ease of use. Point at a word, select some text, or capture a screen region, then use a shortcut to see the result in a floating window without leaving what you are reading. It works with on-screen text in documents, web pages, images, and videos through OCR.

![STra showing a system dictionary definition for a word in a video](docs/images/word-lookup.png)

## Relationship to SnapTra Translator

STra is an independently maintained derivative of [SnapTra Translator](https://github.com/yelog/SnapTraTranslator) by yelog. Thanks to the original author and contributors for the foundation.

Development in STra focuses on single-press shortcuts, dual-engine OCR, dictionary lookup based on the recognized language, and improvements to translation workflows and reliability. Features inherited from the original project continue to evolve here.

## Features

- **Look up words on screen.** Point at a word and press the lookup shortcut. STra combines Apple Vision with a bundled local OCR engine to recognize text and display results from enabled dictionaries. OCR language priorities are configurable, and word lookup uses the recognized language independently of sentence translation settings.
- **Choose your dictionaries.** Select macOS system dictionaries and enable Youdao Dictionary, Google Dictionary, or the English Free Dictionary API. Results retain each source's definitions, phonetics, and examples where available. Word lookup queries dictionaries without invoking Apple's native translation.
- **Translate selected text or a screen region.** The lookup shortcut first checks selected text for a complete entry in the selected system dictionaries, then falls back to sentence translation if none is found. A separate shortcut lets you drag a screen region for OCR and translation. Baidu image translation is also available after configuration.
- **Configure translation services.** Sentence and screenshot text translation support Apple's native translation, Google Translate, OpenAI, Anthropic, Gemini, DeepSeek, Ollama, and oMLX. Choose services, models, endpoints, and language pairs in Settings. Supported LLM services stream their results. Bidirectional translation can detect the direction within a configured pair, with manual direction controls available in the result window.
- **Listen and keep learning.** Configure word and sentence pronunciation separately using Apple, Youdao, Google, or Baidu voices. Learning history keeps lookup counts and review status by word and source language, with search, filters, and TXT, Anki TSV, and CSV export.
- **Stay in your reading flow.** Configure the two shortcuts, move result windows as needed, copy text, and close results with Esc or a click outside. Launch at login is optional.

## Build

### Runtime requirements

- **Apple Silicon, macOS 14 or later:** the application and both bundled OCR libraries target macOS 14.0. The current OCR dependencies do not support Intel Macs.
- **Apple's native translation requires macOS 15 or later**, with the required language packs installed. Newer translation APIs have runtime availability checks and fallbacks; they do not raise the application's deployment target.

The macOS 14 minimum has been checked against source availability, SDK declarations, and binary deployment targets. Build verification was performed on macOS 27.2.1; functional testing on macOS 14, 15, and 26 is still pending.

### Build environment

- Use a complete **Xcode 27.2** installation (the verified toolchain), with its command-line tools selected and license accepted. Xcode 27.2 requires macOS 26.6 or later; see [Apple's Xcode requirements](https://developer.apple.com/xcode/system-requirements).
- The current source references a translation API introduced in the **macOS 26.4 SDK**, so a build needs an SDK that includes that API even though the app targets macOS 14. Older Xcode versions have not been build-tested.
- Internet access is needed for the first build to download locked OCR dependencies and models. Later builds reuse the DerivedData cache.

### Build and run in Xcode

Download or clone this repository, open `STra.xcodeproj`, select the `STra` scheme, and run it with **⌘R**. The project uses local ad-hoc signing and does not require the publisher's certificate or a configured developer team.

### Build from the command line

Run from the repository directory:

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO build
```

Xcode automatically downloads and verifies the pinned dependencies, builds the native OCR engine, and embeds its libraries, models, and licenses. The first build can take several minutes. No parent workspace, prebuilt app, Homebrew, or Python installation is needed. See [OCR dependencies and standalone build](native/README.md) for versions and cache details.

### First launch

Grant **Screen Recording** for OCR and **Accessibility** for global shortcuts and selected-text lookup. In Settings, configure the lookup and region shortcuts, select dictionaries under Services → Word, and enable the sentence translation services you want to use. Online model services require their corresponding configuration and credentials; local model services require a running server. Baidu image translation requires its own credentials.

OCR runs on the Mac. Enabled online dictionaries, translation services, and pronunciation providers receive the relevant text when called; Baidu image translation receives the selected image. Preferences and learning history stay on the Mac, and credentials are stored in Keychain. See [privacy and data handling](docs/privacy.md).

## License

Copyright © 2026 suis73. STra is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`).

The original SnapTra Translator code remains available under the [MIT License](LICENSES/SnapTraTranslator-MIT.txt), with its copyright and permission notice preserved. The GPL applies to STra as a whole; it does not revoke the MIT permissions for the original upstream code. Third-party OCR libraries and models retain their own licenses; see [OCR dependencies](native/README.md).

[Copyright notice](STra/NOTICE.txt)

Built apps include the full GPL and upstream MIT texts in `Contents/Resources/Licenses/`. Distribution DMGs also include `STra-source.zip`, a snapshot of the corresponding build sources with file checksums and the base commit recorded in `SOURCE-MANIFEST.json`. Release downloads should provide that source archive alongside the app and link to the matching source tag.
