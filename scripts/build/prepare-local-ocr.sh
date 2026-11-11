#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
if [[ $# != 1 || "$(uname -m)" != arm64 ]]; then
    echo "Usage on Apple Silicon: $0 <working directory>" >&2
    exit 2
fi
mkdir -p "$1"
work="$(cd "$1" && pwd)"
install="$work/install"
payload="$work/payload"
models="$payload/Resources/LocalOCR"
mkdir -p "$models" "$payload/Frameworks"
cd "$work"

download() {
    local url="$1" path="$2" hash="$3"
    if [[ ! -f "$path" ]]; then
        curl --fail --location --retry 2 --output "$path.partial" "$url"
        mv "$path.partial" "$path"
    fi
    echo "$hash  $path" | shasum -a 256 -c -
}

archive() {
    local repository="$1" tag="$2" filename="$3" hash="$4"
    download "https://codeload.github.com/$repository/tar.gz/refs/tags/$tag" "$filename.tar.gz" "$hash"
    tar -xf "$filename.tar.gz"
}

archive opencv/opencv 4.13.0 opencv 1d40ca017ea51c533cf9fd5cbde5b5fe7ae248291ddf2af99d4c17cf8e13017d
archive tesseract-ocr/tesseract 5.5.1 tesseract a7a3f2a7420cb6a6a94d80c24163e183cf1d2f1bed2df3bbc397c81808a57237
archive DanBloomberg/leptonica 1.85.0 leptonica c01376bce0379d4ea4bc2ec5d5cbddaa49e2f06f88242619ab8c059e21adf233
archive microsoft/onnxruntime v1.31.1 onnxruntime 92ffbf8b97872fd1e73c9eebdf3319d9a3b24919ae438d27db903b72ee08939e

if [[ ! -x "$work/venv/bin/python" ]]; then
    python3.11 -m venv "$work/venv"
fi
"$work/venv/bin/python" -m pip --version >/dev/null 2>&1 || "$work/venv/bin/python" -m ensurepip
"$work/venv/bin/python" -m pip install cmake==4.2.3 ninja==1.13.0 onnxruntime==1.31.1 PyYAML==6.0.3
export PATH="$work/venv/bin:$PATH"
common=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$install"
        -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF)
cmake -S opencv-4.13.0 -B build-opencv "${common[@]}" -DBUILD_LIST=core,imgproc \
    -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF -DWITH_IPP=OFF \
    -DWITH_OPENCL=OFF -DWITH_ITT=OFF -DWITH_KLEIDICV=OFF
cmake --build build-opencv --target install --parallel 6
cmake -S leptonica-1.85.0 -B build-leptonica "${common[@]}" -DBUILD_PROG=OFF \
    -DENABLE_GIF=OFF -DENABLE_JPEG=OFF -DENABLE_OPENJPEG=OFF -DENABLE_PNG=OFF \
    -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_ZLIB=OFF
cmake --build build-leptonica --target install --parallel 6
cmake -S tesseract-5.5.1 -B build-tesseract "${common[@]}" -DCMAKE_PREFIX_PATH="$install" \
    -DBUILD_TESTS=OFF -DBUILD_TRAINING_TOOLS=OFF -DGRAPHICS_DISABLED=ON -DOPENMP_BUILD=OFF -DENABLE_LTO=OFF
cmake --build build-tesseract --target install --parallel 6

ort_package="$(find "$work/venv/lib" -type d -path '*/site-packages/onnxruntime' -print -quit)"
ort="$ort_package/capi/libonnxruntime.1.31.1.dylib"
echo "f8b06155feece624e55e49124340eea279da812529ae6fbc46a9f2be9c9cad2e  $ort" | shasum -a 256 -c -
xcrun clang++ -std=c++17 -fobjc-arc -dynamiclib -mmacosx-version-min=14 \
    -I "$install/include/opencv4" -I "$install/include" \
    -I "$work/onnxruntime-1.31.1/include/onnxruntime/core/session" -I "$work/onnxruntime-1.31.1/include" \
    "$script_dir/local-ocr.mm" "$install/lib/libopencv_imgproc.a" "$install/lib/libopencv_core.a" \
    "$install/lib/opencv4/3rdparty/libtegra_hal.a" "$install/lib/libtesseract.a" "$install/lib/libleptonica.a" \
    "$ort" -lz -framework Foundation -framework Accelerate -Wl,-rpath,@loader_path \
    -install_name @rpath/libSTraLocalOCR.dylib -o "$payload/Frameworks/libSTraLocalOCR.dylib"
cp "$ort" "$payload/Frameworks/libonnxruntime.1.dylib"

detector=https://huggingface.co/PaddlePaddle/PP-OCRv6_small_det_onnx/resolve/28fe5895c24fd108c19eb3e8479f4ab385fbfc62
recognizer=https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_onnx/resolve/b8f84f0b80c529de40b4fbb3544b84fa7233a513
download "$detector/inference.onnx" "$models/det.onnx" d73e0058b7a8086bbd57f3d10b8bcd4ff95363f67e06e2762b5e814fe9c9410e
download "$recognizer/inference.onnx" "$models/rec.onnx" 5435fd747c9e0efe15a96d0b378d5bd157e9492ed8fd80edf08f30d02fa24634
download https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/osd.traineddata \
    "$models/osd.traineddata" 9cf5d576fcc47564f11265841e5ca839001e7e6f38ff7f7aacf46d15a96b00ff
download "$recognizer/inference.yml" inference.yml ab078671bb49f06228eadccd34f1bb501e157f7a047095ffb943ba81512c77d1
python -c 'import json,yaml; print(json.dumps([""] + yaml.safe_load(open("inference.yml"))["PostProcess"]["character_dict"] + [" "], ensure_ascii=False))' > "$models/characters.json"
echo "58168f837168b8865693ed66cc7fb58e04153bdef1fc7eeb5643aa1924da951c  $models/characters.json" | shasum -a 256 -c -

licenses="$models/Licenses"
mkdir -p "$licenses"
cp opencv-4.13.0/LICENSE "$licenses/OpenCV.txt"
cp tesseract-5.5.1/LICENSE "$licenses/Tesseract-and-OSD.txt"
cp tesseract-5.5.1/LICENSE "$licenses/PP-OCRv6.txt"
cp leptonica-1.85.0/leptonica-license.txt "$licenses/Leptonica.txt"
cp "$ort_package/LICENSE" "$licenses/ONNX-Runtime.txt"
cp "$ort_package/ThirdPartyNotices.txt" "$licenses/ONNX-Runtime-ThirdPartyNotices.txt"
echo "Local OCR payload: $payload"
