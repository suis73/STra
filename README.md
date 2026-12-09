# STra

[English](README.md) · [简体中文](README.zh-CN.md)

STra is a macOS menu bar app for looking up on-screen words and translating selected text or a screen region.

- Point at a word and press the lookup shortcut to recognize it with Apple Vision and show dictionary results.
- Select text and press the same shortcut to translate the selection.
- Use the separate region shortcut and drag to translate a screen region. Baidu image translation is available when configured.
- Press Esc or click outside the result to close it. Configure shortcuts, languages, dictionaries and services in Settings.

STra supports macOS 14 and later. Apple's native translation requires macOS 15 or later. Enable Screen Recording for OCR and Accessibility for global shortcuts and selected-text lookup.

## Build

Open `STra.xcodeproj` in Xcode and run the `STra` scheme, or use the following command. See [privacy and data handling](docs/privacy.md).

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Debug build
```

The Apple Silicon target automatically fetches the locked OCR dependencies, builds the native engine and embeds its libraries, models and licenses. The first build needs internet access; later builds use DerivedData caches. A complete Xcode installation is sufficient; Homebrew and Python are not required. See [OCR dependencies and standalone build](native/README.md) for the unsigned-development command, exact versions and cache behavior.

## License

Copyright © 2026 suis73. STra is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`).

The original SnapTra Translator code remains available under the [MIT License](LICENSES/SnapTraTranslator-MIT.txt), with its copyright and permission notice preserved. The GPL applies to STra as a whole; it does not revoke the MIT permissions for the original upstream code. Third-party OCR libraries and models retain their own licenses; see [OCR dependencies](native/README.md).

[Copyright notice](STra/NOTICE.txt)

Built apps include the full GPL and upstream MIT texts in `Contents/Resources/Licenses/`. Distribution DMGs also include `STra-source.zip`, a snapshot of the corresponding build sources with file checksums and the base commit recorded in `SOURCE-MANIFEST.json`. Release downloads should provide that source archive alongside the app and link to the matching source tag.
