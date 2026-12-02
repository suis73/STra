# STra

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

STra は macOS のメニューバーアプリです。画面上の単語を調べたり、選択テキストや画面の一部を翻訳したりできます。

- 単語にポインターを合わせてショートカットを押すと、Apple Vision で認識した単語の辞書結果が表示されます。
- テキストを選択した状態で同じショートカットを押すと、選択内容を翻訳します。
- 範囲選択用のショートカットで画面の一部を翻訳できます。設定済みの場合は百度の画像翻訳も利用できます。
- Esc キーまたはウィンドウの外側をクリックすると結果を閉じられます。

macOS 14 以降に対応し、Apple の翻訳機能は macOS 15 以降が必要です。OCR には画面収録の権限が必要です。グローバルショートカットと選択テキストの取得にはアクセシビリティの権限が必要です。

## ビルド

Xcode で `STra.xcodeproj` を開いて `STra` スキームを実行するか、以下のコマンドを使用します。[データの取り扱い](docs/privacy.md)も参照してください。

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Debug build
```

Apple Silicon 版は固定バージョンの OCR 依存関係を取得し、ネイティブエンジン、モデル、ライブラリ、ライセンスを自動的に組み込みます。初回はインターネット接続が必要です。親ワークスペース、Homebrew、Python は不要です。[OCR ビルド手順](native/README.md)を参照してください。

## License

MIT License

[Copyright notice](STra/NOTICE.txt)
