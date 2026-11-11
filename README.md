# STra

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

STra is a macOS menu bar app for looking up on-screen words and translating selected text or a screen region.

- Point at a word and press the lookup shortcut to recognize it with Apple Vision and show dictionary results.
- Select text and press the same shortcut to translate the selection.
- Use the separate region shortcut and drag to translate a screen region. Baidu image translation is available when configured.
- Press Esc or click outside the result to close it. Configure shortcuts, languages, dictionaries and services in Settings.

STra supports macOS 14 and later. Apple's native translation requires macOS 15 or later. Enable Screen Recording for OCR, Input Monitoring for global shortcuts and Accessibility for selected-text lookup.

## Build

Open `STra.xcodeproj` in Xcode and run the `STra` scheme, or use the following command. See [privacy and data handling](docs/privacy.md).

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Debug build
```

## License

MIT License

[Copyright notice](STra/NOTICE.txt)
