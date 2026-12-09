# STra

[English](README.md) · [简体中文](README.zh-CN.md)

STra 是一款 macOS 菜单栏应用，可识别屏幕上的单词，也可翻译选中的文字或截图区域。

- 鼠标指向单词后按取词快捷键，使用 Apple Vision 识别并展示词典结果。
- 选中文字后按同一快捷键，翻译选区。
- 使用独立的框选快捷键拖出截图区域。配置百度图片翻译后也可使用译图模式。
- 按 Esc 或点击浮窗外关闭结果。快捷键、语言、词典和服务均可在设置中配置。

支持 macOS 14 及以上版本。Apple 原生翻译需要 macOS 15 或以上版本。OCR 需要屏幕录制权限，全局快捷键和划词需要辅助功能权限。

## 构建

在 Xcode 中打开 `STra.xcodeproj`，运行 `STra` scheme，或使用以下命令。数据处理说明见 [隐私文档](docs/privacy.md)。

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Debug build
```

Apple Silicon 版本会自动获取固定版本的 OCR 依赖、编译原生引擎，并将模型、运行库和许可证带入应用。首次构建需要联网，后续使用 DerivedData 缓存；不依赖外层工作区、Homebrew 或 Python。无需发布证书的构建命令和依赖说明见 [OCR 独立构建](native/README.md)。

## 许可证

Copyright © 2026 suis73。STra 采用 [GNU 通用公共许可证第 3 版，仅此版本](LICENSE)（`GPL-3.0-only`）。

SnapTra Translator 的上游原始代码继续按 [MIT 许可](LICENSES/SnapTraTranslator-MIT.txt) 授权，并保留其版权及许可声明。GPL 适用于 STra 整体，不撤销上游原始代码已有的 MIT 授权。第三方 OCR 库和模型保留各自的许可证，详见 [OCR 依赖说明](native/README.md)。

[版权声明](STra/NOTICE.txt)

构建的应用在 `Contents/Resources/Licenses/` 中包含 GPL 和上游 MIT 完整文本。分发 DMG 另附对应构建源码的 `STra-source.zip`，其中 `SOURCE-MANIFEST.json` 记录各文件校验值及基础提交。发布下载时应同时提供该源码压缩包，并链接到匹配的源码标签。
