# 真实 OCR 测试素材

本目录保存 66 张固定截图或裁切图。标注在 [samples.json](samples.json)。取词坐标以左下角为原点，范围是 0 到 1。预期词由人工选择，新闻词框来自浏览器的文字范围，照片词框用原图人工定位。新闻框选参考文本取自网页文字及其渲染行，照片框选为人工转录。全部图片保留真实素材中的字体、标点、背景和拍摄角度。

42 个新闻用例来自维基新闻七篇文章，每篇有 3 个取词和 3 个框选。Chrome 以 2× 像素密度截取实际网页，再从截图裁切。作者为各文章历史列出的维基新闻贡献者。原文及截图网址见 [news-sources.json](news-sources.json)。

| 文章版本 | 截图所用文字许可 |
| --- | --- |
| 英语（2023）、韩语（2022）、俄语（2019） | [CC BY 2.5](https://creativecommons.org/licenses/by/2.5/) |
| 简体中文、繁体中文、日语（2026） | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| 法语（2025） | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |

新闻截图中附带的图片为 NASA、ESA、CSA、STScI 的 [Stephan’s Quintet](https://commons.wikimedia.org/wiki/File:Stephan%27s_Quintet_taken_by_James_Webb_Space_Telescope.jpg) 和 NASA 的 [Orion Snaps a Selfie During External Inspection](https://commons.wikimedia.org/wiki/File:Orion_Snaps_a_Selfie_During_External_Inspection_(vertical).jpg)。图片许可见各自的原图页。

24 个照片用例来自下列 Wikimedia Commons 文件。每张有两个取词裁切和一个框选裁切。改动为缩放和裁切，裁切图沿用各原图许可。

| 用例 ID 前缀 | 来源与作者 | 许可 |
| --- | --- | --- |
| `photo-ainu` | [Multilingual sign at Ainu Museum](https://commons.wikimedia.org/wiki/File:Multilingual_sign_at_Ainu_Museum_(Shiraoi).JPG)，Abasaa | 公共领域 |
| `photo-ebisu` | [Russian-language sign at Ebisu station](https://commons.wikimedia.org/wiki/File:Russian-language_sign_at_Ebisu_station.jpg)，Syced | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| `photo-welcome` | [Welcome banner](https://commons.wikimedia.org/wiki/File:Welcome_banner.jpg)，eyesplash Mikul 原图，Danapit 裁切 | [CC BY-SA 2.0](https://creativecommons.org/licenses/by-sa/2.0/) |
| `photo-chinatown` | [ChinatownRoadsign00](https://commons.wikimedia.org/wiki/File:ChinatownRoadsign00.jpg)，WhisperToMe | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| `photo-ottawa` | [Bilingual Stop Sign, Parliament Hill](https://commons.wikimedia.org/wiki/File:Bilingual_Stop_Sign,_Parliament_Hill,_Ottawa,_Ontario_(30069234595).jpg)，Ken Lund | [CC BY-SA 2.0](https://creativecommons.org/licenses/by-sa/2.0/) |
| `photo-wakkanai` | [Road traffic sign with Russian, Wakkanai](https://commons.wikimedia.org/wiki/File:Road_traffic_sign_with_Russian,_Wakkanai,_Hokkaido,_Japan.jpg)，tail_furry | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| `photo-customs` | [Customs Info sign in New Chitose Airport](https://commons.wikimedia.org/wiki/File:Customs_Info_sign_multilingual_in_New_Chitose_Airport.jpg)，Ominae | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| `photo-osaka` | [Arrival Signs in Osaka Airport](https://commons.wikimedia.org/wiki/File:Arrival_Signs_in_Osaka_Airport.JPG)，Ominae | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
