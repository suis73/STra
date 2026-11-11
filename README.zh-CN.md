# STra

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

STra 是一款 macOS 菜单栏应用，可识别屏幕上的单词，也可翻译选中的文字或截图区域。

- 鼠标指向单词后按取词快捷键，使用 Apple Vision 识别并展示词典结果。
- 选中文字后按同一快捷键，翻译选区。
- 使用独立的框选快捷键拖出截图区域。配置百度图片翻译后也可使用译图模式。
- 按 Esc 或点击浮窗外关闭结果。快捷键、语言、词典和服务均可在设置中配置。

支持 macOS 14 及以上版本。Apple 原生翻译需要 macOS 15 或以上版本。OCR、全局快捷键和划词分别使用屏幕录制、输入监控和辅助功能权限。

## 构建

在 Xcode 中打开 `STra.xcodeproj`，运行 `STra` scheme，或使用以下命令。数据处理说明见 [隐私文档](docs/privacy.md)。

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Debug build
```

## License

MIT License

[Copyright notice](STra/NOTICE.txt)
