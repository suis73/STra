# STra

[English](README.md) · [简体中文](README.zh-CN.md)

STra 是一款追求极简与易用性的 macOS 原生应用，常驻菜单栏，提供取词与翻译功能。阅读时，将鼠标指向单词、选中文字或框选屏幕区域，按下快捷键即可在浮窗中查看结果。借助 OCR，也能查询文档、网页、图片和视频中的屏幕文字。

![STra 识别视频中的单词并显示系统词典释义](docs/images/word-lookup.png)

## 与 SnapTra Translator 的关系

STra 是基于 yelog 的 [SnapTra Translator](https://github.com/yelog/SnapTraTranslator) 二次开发、独立维护的衍生项目。感谢原作者及贡献者奠定的基础。

STra 的后续开发主要围绕单次按键交互、双引擎 OCR、按识别语言查询词典，以及翻译流程和稳定性展开；继承自原项目的功能也在此基础上继续调整和完善。

## 功能介绍

- **屏幕取词。** 将鼠标指向单词，按下取词快捷键，即可识别文字并查看已启用词典的查询结果。Apple Vision 与随包本地 OCR 引擎协同识别，支持设置 OCR 优先识别语言；单词查询按实际识别语言进行，独立于句子翻译的语言设置。
- **多词典查询。** 可选择 macOS 系统词库，并启用有道词典、Google 字典和提供英英释义的免费词典 API。各来源分别展示可用的释义、音标和例句。单词查询仅使用词典，不调用 Apple 原生翻译。
- **划词与框选翻译。** 选中文字后按取词快捷键，先查询已选系统词典中的完整词条，查无词条时再调用句子翻译。使用独立的框选快捷键，可拖出屏幕区域识别并翻译文字；配置百度图片翻译后，也可使用译图模式。
- **可配置的翻译服务。** 句子及截图文字翻译支持 Apple 原生翻译、Google 翻译，以及 OpenAI、Anthropic、Gemini、DeepSeek、Ollama 和 oMLX。在设置中选择服务、模型、接口地址和语言对，支持的 LLM 服务可流式显示结果。双向翻译可在配置的语言对内判断方向，也可在结果浮窗中手动切换。
- **发音与学习记录。** 单词和句子可分别选择 Apple、有道、Google 或百度发音。学习记录按单词和源语言保存查询次数与复习状态，支持搜索、筛选，以及导出 TXT、Anki TSV 和 CSV。
- **围绕阅读的交互。** 两组快捷键均可自定义，结果浮窗支持拖动和复制，按 Esc 或点击浮窗外即可关闭，也可按需开启登录时启动。

## Build 指引

### 运行要求

- **Apple Silicon、macOS 14 或以上版本：**应用和两份随包 OCR 动态库的最低部署版本均为 macOS 14.0，当前 OCR 依赖集不支持 Intel Mac。
- **Apple 原生翻译需要 macOS 15 或以上版本**，并安装所需语言包。较新的翻译 API 已有运行时版本判断和回退，不会提高应用的最低部署版本。

macOS 14 的最低要求已从源码可用性、SDK 声明和二进制部署信息核对。本次构建验证环境为 macOS 27.2.1；macOS 14、15 和 26 上的功能验收仍待完成。

### 构建环境

- 使用完整的 **Xcode 27.2**（已验证的工具链），选择对应命令行工具并接受许可协议。Xcode 27.2 本身需要 macOS 26.6 或以上版本，详见 [Apple 的 Xcode 系统要求](https://developer.apple.com/xcode/system-requirements)。
- 当前源码引用了 **macOS 26.4 SDK** 新增的翻译 API，因此编译需要包含该 API 的 SDK，应用的运行部署目标仍为 macOS 14。更早的 Xcode 版本尚未进行构建验证。
- 首次构建需要联网下载锁定版本的 OCR 依赖和模型，后续构建复用 DerivedData 缓存。

### 使用 Xcode 构建和运行

下载或克隆本仓库，打开 `STra.xcodeproj`，选择 `STra` scheme，按 **⌘R** 运行。项目默认使用本地 ad-hoc 签名，无需发布者证书或配置开发团队。

### 使用命令行构建

在仓库目录运行：

```sh
xcodebuild -project STra.xcodeproj -scheme STra -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO build
```

Xcode 会自动下载并校验固定版本依赖、编译原生 OCR 引擎，并将运行库、模型和许可证嵌入应用。首次构建可能需要数分钟，无需外层工作区、已有应用包、Homebrew 或 Python。依赖版本和缓存说明见 [OCR 独立构建文档](native/README.md)。

### 首次启动

为 OCR 授予**屏幕录制**权限，为全局快捷键和划词授予**辅助功能**权限。在设置中配置取词与框选快捷键，在「服务 → 单词」中选择词典，并启用需要的句子翻译服务。在线模型服务需要相应的配置和凭据，本地模型服务需要先启动对应服务端；百度图片翻译需要单独配置凭据。

OCR 在 Mac 本地处理。调用已启用的在线词典、翻译或发音服务时，会向对应服务发送相关文字；使用百度图片翻译时，会发送选中的图片。设置和学习记录保存在本机，凭据保存在钥匙串中。详见 [隐私与数据处理说明](docs/privacy.md)。

## 许可证

Copyright © 2026 suis73。STra 采用 [GNU 通用公共许可证第 3 版，仅此版本](LICENSE)（`GPL-3.0-only`）。

SnapTra Translator 的上游原始代码继续按 [MIT 许可](LICENSES/SnapTraTranslator-MIT.txt) 授权，并保留其版权及许可声明。GPL 适用于 STra 整体，不撤销上游原始代码已有的 MIT 授权。第三方 OCR 库和模型保留各自的许可证，详见 [OCR 依赖说明](native/README.md)。

[版权声明](STra/NOTICE.txt)

构建的应用在 `Contents/Resources/Licenses/` 中包含 GPL 和上游 MIT 完整文本。分发 DMG 另附对应构建源码的 `STra-source.zip`，其中 `SOURCE-MANIFEST.json` 记录各文件校验值及基础提交。发布下载时应同时提供该源码压缩包，并链接到匹配的源码标签。
