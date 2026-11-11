# 复现 STra OCR 基准

在 STra 仓库根目录运行。基准程序编译当前仓库里的 OCR 源码，生成 35 个 Core Text 合成用例，再载入 42 个真实新闻网页截图用例和 24 个真实照片裁切用例。省略 `fixtures` 命令的第三个路径参数可复跑原来的 35 例。候选通过独立的 Python 环境运行。 [真实素材来源和标注](fixtures/real/README.md)

```sh
bench_dir="$(mktemp -d /tmp/stra-ocr-bench.XXXXXX)"
swiftc -O -swift-version 5 -default-isolation MainActor \
  scripts/ocr-benchmark/Benchmark.swift STra/OCRService.swift \
  STra/OCRRecognitionExecutor.swift STra/SystemDictionaryService.swift \
  -o "$bench_dir/benchmark"
"$bench_dir/benchmark" fixtures "$bench_dir/fixtures" scripts/ocr-benchmark/fixtures/real
"$bench_dir/benchmark" vision "$bench_dir/fixtures" 3 > "$bench_dir/vision-startup-only.json"
"$bench_dir/benchmark" vision-prewarmed "$bench_dir/fixtures" 3 > "$bench_dir/vision.json"

python3.11 -m venv "$bench_dir/venv"
"$bench_dir/venv/bin/pip" install \
  coremltools==9.0 onnxruntime==1.31.1 opencv-python-headless==4.13.0.92 \
  numpy==2.4.6 pyclipper==1.4.0 PyYAML==6.0.3
```

将以下文件放入 `$bench_dir`，保留表中目录结构。

| 本地目录 | 固定来源 |
|---|---|
| `artefacts/` | 从 [Core ML 转换项目的固定提交](https://github.com/gsdali/coreml-paddleocr/tree/2a574c0a2397b9e7b3e7427083f91096d22c0f43) 复制 `artefacts/`，包含检测和识别两个完整 `.mlpackage`。 |
| `PP-OCRv5_mobile_rec/` | [飞桨 v5 识别字符表 inference.yml](https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_rec/resolve/682f20538d8c086cb2128e5cfac775e6c4904e85/inference.yml) |
| `PP-OCRv6_small_det_onnx/` | [飞桨 v6 检测模型目录](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_det_onnx/tree/28fe5895c24fd108c19eb3e8479f4ab385fbfc62) 中的 `inference.onnx` 和 `inference.yml`。 |
| `PP-OCRv6_small_rec_onnx/` | [飞桨 v6 识别模型目录](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_onnx/tree/b8f84f0b80c529de40b4fbb3544b84fa7233a513) 中的 `inference.onnx` 和 `inference.yml`。 |
| `PP-OCRv6_medium_det_onnx/` | [飞桨 v6 Medium 检测模型目录](https://huggingface.co/PaddlePaddle/PP-OCRv6_medium_det_onnx/tree/61323801669c338b7891481ec7bac61ce31b576a) 中的 `inference.onnx` 和 `inference.yml`。 |
| `PP-OCRv6_medium_rec_onnx/` | [飞桨 v6 Medium 识别模型目录](https://huggingface.co/PaddlePaddle/PP-OCRv6_medium_rec_onnx/tree/50c7eacafc52fa7bcf4194e8cd08e46f8558504b) 中的 `inference.onnx` 和 `inference.yml`。 |

```sh
for variant in small-small small-medium medium-medium; do
  "$bench_dir/venv/bin/python" scripts/ocr-benchmark/paddle.py \
    v6 "$bench_dir" "$bench_dir/fixtures" "$bench_dir/$variant-raw.json" --rounds 3 \
    --v6-detection "${variant%-*}" --v6-recognition "${variant#*-}"
  "$bench_dir/benchmark" score "$bench_dir/fixtures" "$bench_dir/$variant-raw.json" \
    > "$bench_dir/$variant.json"
done
python3 scripts/ocr-benchmark/summarize.py "$bench_dir/fixtures/samples.json" \
  "$bench_dir/vision.json" "$bench_dir/small-small.json" \
  "$bench_dir/small-medium.json" "$bench_dir/medium-medium.json" --summary-only
```

`summarize.py` 支持 `--source real`、`news`、`photo` 或 `synthetic` 查看对应素材组。追加 `--summary-only` 可隐藏逐样例差异。

`vision` 只使用 STra 原有的预热，用于观察首次处理不同素材时的超时和连续失败。`vision-prewarmed` 在每套语言配置的正式计时前，用 60 秒预算逐图执行一次识别，随后恢复现有的生产超时。若首轮 Vision 的失败使后续调用立即返回，稳态速度应取无失败的测量。

单独测新进程第一次取词时，Vision 用 `vision-first "$bench_dir/fixtures" 1`，框选用参数 `2`。候选在原命令后追加 `--first word` 或 `--first region`，每次启动一个新进程。候选启动数据含会话初始化和首次预热。Vision 使用现有 OCRService 的首次等待路径。PNG 解码、Python 导入和翻译耗时在计时范围之外。候选先测图像预处理到字符坐标，再加上同一套 Swift 分词、命中或阅读顺序拼接的耗时。

可先用 `xcrun coremlcompiler compile` 编译两个 v5 `.mlpackage` 到同一目录，再把 `--compiled-v5 <目录>` 加到 v5 命令，以独立测量预编译模型的首次调用。

在 v6 命令后追加 `--v6-recognition medium` 可测 Small 检测配 Medium 识别，再追加 `--v6-detection medium` 可测完整 Medium。每种组合使用独立的输出文件，然后执行相同的 `score` 和 `summarize.py`。

Vision 和 Core ML 需要正常的 macOS 图像与计算服务。若运行环境限制访问这些服务，先用 `vision-first` 检查是否能取到 `bird`，避免把环境失败记录为模型性能。

## 双引擎与签名包

在 Apple Silicon Mac 上用 Python 3.11 和 Xcode 准备本地 OCR 资源。脚本固定原生依赖和权重版本，运行时从 App 内读取模型。

```sh
scripts/build/prepare-local-ocr.sh "$bench_dir/local-ocr"
STRA_LOCAL_OCR_PAYLOAD="$bench_dir/local-ocr/payload" \
  STRA_TEST_DIST="$PWD/../dist/dual-ocr" ../package-test-app.sh
swiftc -O -target arm64-apple-macosx14.0 -module-cache-path "$bench_dir/module-cache" \
  -swift-version 5 -default-isolation MainActor \
  scripts/ocr-benchmark/Benchmark.swift STra/{OCRService,OCRRecognitionExecutor,SystemDictionaryService,DualOCR,LocalOCREngine}.swift \
  -o "$bench_dir/benchmark"
app_contents="$PWD/../dist/dual-ocr/STra.app/Contents"
"$bench_dir/benchmark" dual "$bench_dir/fixtures" "$app_contents" > "$bench_dir/dual-warm.json"
"$bench_dir/benchmark" dual-cold "$bench_dir/fixtures" "$app_contents" > "$bench_dir/dual-cold.json"
"$bench_dir/benchmark" dual-gate "$bench_dir/fixtures" "$app_contents" > "$bench_dir/dual-gate.json"
```

`dual` 和 `dual-cold` 各跑原有 101 例及新增 6 例。冷启动模拟额外延迟 Vision 400 ms。 `dual-gate` 在独立进程只跑新增样例，避免上一个用例的 Vision 超时占用通道。基准复用 App 中的仲裁、语言检查、分词及命中逻辑，计时从提交截图开始，到收到第一份可用文字为止。App 界面的计时可在统一日志的 `DualOCR` 类别中查看。
