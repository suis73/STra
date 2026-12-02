#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

native="$(cd "$(dirname "$0")" && pwd)"
cache="${1:?OCR dependency cache directory}"
output="${2:?OCR build products directory}"
architectures="${3:-$(uname -m)}"
if [[ "$architectures" != arm64 ]]; then
    echo "Unsupported OCR architecture: $architectures (the pinned runtime supports Apple Silicon)" >&2
    exit 1
fi
mkdir -p "$cache" "$output"
cache="$(cd "$cache" && pwd)"
output="$(cd "$output" && pwd)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
toolchain="$(xcrun clang++ --version)"
dependency_key="$({ cat "$native/dependencies.lock"; echo "$architectures $sdk $toolchain"; } | shasum -a 256 | awk '{print $1}')"
key="$({ cat "$native/"{build-ocr.sh,models.sha256,local-ocr.mm,characters.json}; echo "$dependency_key"; } | shasum -a 256 | awk '{print $1}')"
artifact="$cache/artifacts/$key"

if [[ ! -f "$artifact/files.sha256" ]] || ! (cd "$artifact" && shasum -a 256 -c files.sha256 >/dev/null 2>&1); then
    downloads="$cache/downloads"
    sources="$cache/sources"
    mkdir -p "$downloads" "$sources"
    while IFS=$'\t' read -r filename hash url; do
        [[ -z "$filename" || "$filename" == \#* ]] && continue
        if [[ ! "$hash" =~ ^[0-9a-f]{64}$ ]]; then echo "Invalid SHA-256 for $filename" >&2; exit 1; fi
        file="$downloads/$filename"
        if [[ ! -f "$file" ]] || ! echo "$hash  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
            echo "Fetching OCR dependency: $filename"
            curl --fail --location --show-error --silent --connect-timeout 30 --max-time 1200 --retry 2 --retry-all-errors --output "$file.partial" "$url"
            echo "$hash  $file.partial" | shasum -a 256 -c -
            mv "$file.partial" "$file"
        fi
    done < "$native/dependencies.lock"

    for name in cmake-4.2.3 opencv-4.13.0 tesseract-5.5.1 leptonica-1.85.0; do
        if [[ ! -f "$sources/$name.extracted" ]]; then
            tar -xf "$downloads/$name.tar.gz" -C "$sources"
            touch "$sources/$name.extracted"
        fi
    done
    if [[ ! -f "$sources/onnxruntime.extracted" ]]; then
        unzip -q -o "$downloads/onnxruntime-1.31.1.nupkg" -d "$sources/onnxruntime"
        touch "$sources/onnxruntime.extracted"
    fi
    for kind in det rec; do
        if [[ ! -f "$sources/$kind-model.extracted" ]]; then
            tar -xf "$downloads/$kind-model.tar" -C "$sources"
            touch "$sources/$kind-model.extracted"
        fi
    done
    cmake="$sources/cmake-4.2.3-macos-universal/CMake.app/Contents/bin/cmake"
    ort="$sources/onnxruntime"
    # Configure with Xcode's SDK; no Homebrew, Python or globally installed CMake is needed.
    export SDKROOT="$sdk"
    rm -rf "$artifact"
    mkdir -p "$artifact/Frameworks" "$artifact/Resources/LocalOCR/Licenses"
    arch=arm64
    build="$cache/builds/$dependency_key"
    prefix="$build/install"
    common=(-G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix"
        -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES="$arch"
        -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local")
    "$cmake" -S "$sources/opencv-4.13.0" -B "$build/opencv" "${common[@]}" \
        -DBUILD_LIST=core,imgproc -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF \
        -DWITH_IPP=OFF -DWITH_OPENCL=OFF -DWITH_ITT=OFF -DWITH_KLEIDICV=OFF
    "$cmake" --build "$build/opencv" --target install --parallel 6
    "$cmake" -S "$sources/leptonica-1.85.0" -B "$build/leptonica" "${common[@]}" \
        -DBUILD_PROG=OFF -DENABLE_GIF=OFF -DENABLE_JPEG=OFF -DENABLE_OPENJPEG=OFF \
        -DENABLE_PNG=OFF -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_ZLIB=OFF
    "$cmake" --build "$build/leptonica" --target install --parallel 6
    "$cmake" -S "$sources/tesseract-5.5.1" -B "$build/tesseract" "${common[@]}" \
        -DCMAKE_PREFIX_PATH="$prefix" -DBUILD_TESTS=OFF -DBUILD_TRAINING_TOOLS=OFF \
        -DGRAPHICS_DISABLED=ON -DOPENMP_BUILD=OFF -DENABLE_LTO=OFF \
        -DDISABLE_CURL=ON -DDISABLE_ARCHIVE=ON
    "$cmake" --build "$build/tesseract" --target install --parallel 6

    rid=osx-arm64
    runtime="$build/libonnxruntime.1.dylib"
    cp "$ort/runtimes/$rid/native/libonnxruntime.dylib" "$runtime"
    static_libraries=("$prefix/lib/libopencv_imgproc.a" "$prefix/lib/libopencv_core.a")
    if [[ -f "$prefix/lib/opencv4/3rdparty/libtegra_hal.a" ]]; then static_libraries+=("$prefix/lib/opencv4/3rdparty/libtegra_hal.a"); fi
    local_library="$build/libSTraLocalOCR.dylib"
    xcrun clang++ -std=c++17 -fobjc-arc -dynamiclib -arch "$arch" -isysroot "$sdk" -mmacosx-version-min=14 \
        -I "$prefix/include/opencv4" -I "$prefix/include" -I "$ort/build/native/include" \
        "$native/local-ocr.mm" "${static_libraries[@]}" "$prefix/lib/libtesseract.a" "$prefix/lib/libleptonica.a" "$runtime" \
        -lz -framework Foundation -framework Accelerate -Wl,-rpath,@loader_path \
        -install_name @rpath/libSTraLocalOCR.dylib -o "$local_library"
    cp "$local_library" "$artifact/Frameworks/libSTraLocalOCR.dylib"
    cp "$runtime" "$artifact/Frameworks/libonnxruntime.1.dylib"
    models="$artifact/Resources/LocalOCR"
    cp "$sources/PP-OCRv6_small_det_onnx_infer/inference.onnx" "$models/det.onnx"
    cp "$sources/PP-OCRv6_small_rec_onnx_infer/inference.onnx" "$models/rec.onnx"
    cp "$downloads/osd.traineddata" "$models/"
    cp "$native/characters.json" "$models/characters.json"
    (cd "$models" && shasum -a 256 -c "$native/models.sha256")
    licenses="$models/Licenses"
    cp "$sources/opencv-4.13.0/LICENSE" "$licenses/OpenCV.txt"
    cp "$sources/tesseract-5.5.1/LICENSE" "$licenses/Tesseract-and-OSD.txt"
    cp "$sources/leptonica-1.85.0/leptonica-license.txt" "$licenses/Leptonica.txt"
    cp "$downloads/paddle-license.txt" "$licenses/PP-OCRv6.txt"
    cp "$ort/LICENSE" "$licenses/ONNX-Runtime.txt"
    cp "$ort/ThirdPartyNotices.txt" "$licenses/ONNX-Runtime-ThirdPartyNotices.txt"
    (cd "$artifact" && find Frameworks Resources -type f -exec shasum -a 256 {} + > files.sha256)
fi

ditto "$artifact/Frameworks" "$output/Frameworks"
ditto "$artifact/Resources" "$output/Resources"
echo "Built complete local OCR dependency products: $output"
