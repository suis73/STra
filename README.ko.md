# STra

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

STra는 화면의 단어를 찾고 선택한 텍스트나 화면 영역을 번역하는 macOS 메뉴 막대 앱입니다.

- 단어에 포인터를 올리고 단축키를 누르면 Apple Vision으로 인식한 단어의 사전 결과가 표시됩니다.
- 텍스트를 선택한 뒤 같은 단축키를 누르면 선택 영역을 번역합니다.
- 별도의 영역 선택 단축키로 화면 일부를 번역할 수 있습니다. 설정 후 바이두 이미지 번역도 사용할 수 있습니다.
- Esc를 누르거나 결과 창 밖을 클릭하면 창이 닫힙니다.

macOS 14 이상을 지원하며 Apple 번역 기능은 macOS 15 이상이 필요합니다. OCR, 전역 단축키, 선택 텍스트 읽기에는 각각 화면 기록, 입력 모니터링, 손쉬운 사용 권한이 필요합니다.

## 빌드

Xcode에서 `STra.xcodeproj`를 열고 `STra` 스킴을 실행하거나 아래 명령을 사용하세요. [데이터 처리 안내](docs/privacy.md)도 참조할 수 있습니다.

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Debug build
```

## License

MIT License

[Copyright notice](STra/NOTICE.txt)
