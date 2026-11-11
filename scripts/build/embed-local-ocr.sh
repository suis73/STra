#!/usr/bin/env bash
set -euo pipefail

payload="${1:?Local OCR payload directory}"
app="${2:?STra.app path}"
identity="${3:-}"
frameworks="$app/Contents/Frameworks"
resources="$app/Contents/Resources"
for file in Frameworks/{libSTraLocalOCR,libonnxruntime.1}.dylib Resources/LocalOCR/{det.onnx,rec.onnx,characters.json,osd.traineddata}; do
    test -s "$payload/$file"
done

mkdir -p "$frameworks"
ditto "$payload/Frameworks/libSTraLocalOCR.dylib" "$frameworks/libSTraLocalOCR.dylib"
ditto "$payload/Frameworks/libonnxruntime.1.dylib" "$frameworks/libonnxruntime.1.dylib"
ditto "$payload/Resources/LocalOCR" "$resources/LocalOCR"

if [[ -n "$identity" ]]; then
    codesign --force --sign "$identity" "$frameworks/libSTraLocalOCR.dylib" "$frameworks/libonnxruntime.1.dylib"
    codesign --force --sign "$identity" --preserve-metadata=identifier,entitlements,flags,runtime "$app"
fi
