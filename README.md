<div align="center">

<img src="App/Assets.xcassets/BrandIcon.imageset/BrandIcon.png" width="128" height="128" alt="幻彩希阅读" />

# 幻彩希阅读

**搜书快一点，读书舒服一点。**

一款优先兼容阅读（Legado）书源的开源 iOS / iPadOS 多格式阅读器

![iOS 15+](https://img.shields.io/badge/iOS-15%2B-315C50)
![Swift](https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white)
[![GPL v3](https://img.shields.io/badge/License-GPL%20v3-blue)](LICENSE)

[下载安装](#下载安装) · [主要功能](#主要功能) · [应用截图](#应用截图) · [快速开始](#快速开始) · [书源说明](#书源说明) · [更新日志](CHANGELOG.md) · [问题反馈](https://github.com/hcx1002/legado-ios/issues)

</div>

**幻彩希阅读**是一款面向 iOS / iPadOS 的开源阅读应用，由 [幻彩希](https://github.com/hcx1002) 基于 [Aminark/legado-ios](https://github.com/Aminark/legado-ios) 二次开发与维护。应用优先兼容阅读（Legado）书源与备份格式，支持小说、漫画、听书与本地 **TXT / EPUB / PDF / CBZ·ZIP** 阅读，并内置 **WebDAV 云同步**与**局域网 Web 电脑端阅读 / Wi-Fi 传书**能力。

> **免责声明**：本应用不提供、内置或分发任何网络书源与在线书库。书源需由用户自行获取或编写后导入。

## 下载安装

支持 **iOS / iPadOS 15.0 及以上**。

[![siboot 免电脑安装教程](https://img.shields.io/badge/siboot-%E5%85%8D%E7%94%B5%E8%84%91%E5%AE%89%E8%A3%85%E6%95%99%E7%A8%8B-315C50?style=for-the-badge)](https://hcx1002.github.io/legado-ios/#siboot)
[![添加到 SideStore](https://img.shields.io/badge/SideStore-%E4%B8%80%E9%94%AE%E6%B7%BB%E5%8A%A0%E6%BA%90-315C50?style=for-the-badge)](https://hcx1002.github.io/legado-ios/?open=sidestore)
[![添加到 AltStore Classic](https://img.shields.io/badge/AltStore%20Classic-%E4%B8%80%E9%94%AE%E6%B7%BB%E5%8A%A0%E6%BA%90-315C50?style=for-the-badge)](https://hcx1002.github.io/legado-ios/?open=altstore)
[![打开安装与源页面](https://img.shields.io/badge/%E5%AE%89%E8%A3%85%E4%B8%8E%E6%BA%90%E9%A1%B5%E9%9D%A2-GitHub%20Pages-4A7C6F?style=for-the-badge)](https://hcx1002.github.io/legado-ios/)

- **siboot 免电脑自签安装（推荐，AltStore 替代方案）**：近期 AltStore 可能不可用，实测可通过开源工具 [siboot](https://github.com/FrizzleM/siboot) 配合 `a-Shell` 在 iPhone / iPad 本机直接安装自定义 `.ipa`，完整步骤见 [siboot 安装教程（GitHub Pages）](https://hcx1002.github.io/legado-ios/#siboot)。
- **AltStore Classic / SideStore / LiveContainer 应用源**：在 iOS 设备上点击上方按钮一键添加，或在客户端「Sources → +」中手动添加源地址，后续发版可直接获取更新：
  ```text
  https://raw.githubusercontent.com/hcx1002/legado-ios/main/docs/altstore.json
  ```
- **IPA 下载**：前往 [GitHub Releases](https://github.com/hcx1002/legado-ios/releases) 下载未签名 `.ipa` 文件（附 `SHA256SUMS` 校验），使用自己的签名工具或自签证书安装。
- **巨魔安装**：已支持 [TrollStore](https://github.com/opa334/TrollStore) 的设备可直接安装 IPA。
- **应用内检查更新**：安装后可在「我的 → 关于」实时检查最新版本、查看更新说明或一键跳转应用源。
- **源码构建**：使用 macOS 和 Xcode 打开 `Legado.xcodeproj` 编译运行，详见 [开发指南](docs/DEVELOPMENT.md)。

## 主要功能

### 多格式阅读与听书

| 功能 | 说明 |
| --- | --- |
| 沉浸式文字阅读 | 支持字号、行距、边距、自定义 TTF 字体导入、日夜主题联动与 E-Ink 模式；提供仿真 / 平移 / 滚动翻页、自动阅读、音量键翻页、后台预缓存后续 5 章、目录与书签 |
| 阅读增强工具 | 支持简繁转换（含 JS `t2s`/`s2t`）、词典规则阅读页查词、本章 / 全书搜索、单章换源、换封面、书籍信息编辑、本章生效净化规则即时开关，以及正文内嵌图片图文混排 |
| 段评与章评 | 支持 `ruleReview` 本章评论，并原生渲染书源内联 SVG 段评 / 本章说卡片，点击即可半屏弹窗查看评论 |
| 本地 TXT / EPUB | TXT 智能编码探测、自定义目录规则、重新分章与段落重排；基于 Readium 支持无 DRM EPUB 2/3 原书排版与纯文本朗读双模式切换，并支持将缓存网络书或本地 TXT 导出为 EPUB |
| 原生 PDF 阅读 | 基于系统 `PDFKit` 实现，支持双指缩放、连续滚动 / 单页 / 双页对照、夜间反色护眼、大纲目录跳转、文档内搜索与切回纯文本模式 |
| 漫画阅读 | 支持漫画书源及本地 `.cbz` / `.zip` 漫画压缩包按需流式解码（含小说压缩包自动解包）；提供条漫滚动、横向单页 / 日漫右翻左、横屏双页、双指与双击缩放及护眼暗色滤镜 |
| 语音朗读与听书 | 支持系统语音朗读与自定义 HTTP TTS；内置听书书源原生音频播放器，支持后台与锁屏控制、0.75x–2.5x 倍速、定时停止、循环模式与毫秒级进度记忆 |

### 书源与规则兼容

| 功能 | 说明 |
| --- | --- |
| 多种导入方式 | 支持 JSON、本地文件、URL、`legado://` / `yuedu://` 一键导入、二维码扫描与 Sigma 分享口令（可选剪贴板自动识别） |
| 深度规则兼容 | 支持持久化 Cookie 跨重启保留、`loginUi` / `loginUrl` 登录、`loginCheckJs` 自动检测恢复、原生验证码弹窗、TTF 字体反爬解析（`QueryTTF`）、`payAction` / `callBackJs`、正文与封面图片解密（`imageDecode` / `coverDecodeJs`），并专项优化了大灰狼书源的搜索、排版与段评交互 |
| 发现与搜索 | 多书源并发搜索、结果缓存、同书多源合并与快捷范围筛选（分组 / 单源 / 精准搜索）；发现页支持动态交互控件与规则脚本刷新 |
| 书源管理与校验 | 支持多阶段批量书源校验（搜索 / 发现 / 详情 / 目录 / 正文，自动标注失效分组）、状态筛选、置顶置底、多选反选、批量开关发现、单源 / 批量导出 JSON 与单源调试 |

### 跨设备同步与局域网服务

| 功能 | 说明 |
| --- | --- |
| WebDAV 备份与同步 | 兼容 Android 阅读 `backup.zip` 备份格式（支持解密 Android 加密备份），支持坚果云等标准 WebDAV 云端 / 本地备份恢复、钥匙串安全存密、阅读进度双向同步与启动自动备份 |
| WebDAV 远程书库 | 直接浏览、上传、下载与管理 WebDAV 远程书库中的电子书文件 |
| 局域网 Web 阅读与传书 | 内置零外网依赖的离线局域网 HTTP 电脑端阅读器（多套护眼主题、目录抽屉、键盘翻章、全网搜书入架、阅读进度实时回写手机）与拖拽 Wi-Fi 传书，支持扫码快速访问 |

### 书架、视觉与阅读工具

| 功能 | 说明 |
| --- | --- |
| 液态玻璃书架与性能 | 一体化海报水晶书架卡片与「暗夜琉璃」深色模式；支持列表 / 网格视图、自定义分组与排序、追更过滤、多选批量管理；冷启动快照首帧秒开与后台预合成渲染缓存，滑动更流畅 |
| 订阅与工具 | 支持替换净化规则、规则订阅、RSS 订阅源（含搜索 / 分页 / 收藏）、阅读记录、阅读时长统计、离线章节缓存与本地文件管理 |

## 应用截图

<table>
  <tr>
    <td align="center"><strong>书架</strong><br /><a href="docs/images/bookshelf.png"><img src="docs/images/bookshelf.png" width="230" alt="幻彩希阅读书架" /></a></td>
    <td align="center"><strong>搜书</strong><br /><a href="docs/images/search.png"><img src="docs/images/search.png" width="230" alt="幻彩希阅读搜索结果与缓存展示" /></a></td>
    <td align="center"><strong>书源管理</strong><br /><a href="docs/images/sources.png"><img src="docs/images/sources.png" width="230" alt="幻彩希阅读书源管理" /></a></td>
  </tr>
  <tr>
    <td align="center"><strong>日间阅读</strong><br /><a href="docs/images/reader.png"><img src="docs/images/reader.png" width="230" alt="幻彩希阅读纸色主题" /></a></td>
    <td align="center"><strong>夜间阅读</strong><br /><a href="docs/images/reader-dark.png"><img src="docs/images/reader-dark.png" width="230" alt="幻彩希阅读夜间主题" /></a></td>
    <td align="center"><strong>我的</strong><br /><a href="docs/images/profile.png"><img src="docs/images/profile.png" width="230" alt="幻彩希阅读个人中心" /></a></td>
  </tr>
</table>

<details>
<summary>查看更多截图：发现、阅读统计、关于</summary>

<table>
  <tr>
    <td align="center"><strong>发现</strong><br /><a href="docs/images/explore.png"><img src="docs/images/explore.png" width="230" alt="幻彩希阅读发现页面" /></a></td>
    <td align="center"><strong>阅读统计</strong><br /><a href="docs/images/statistics.png"><img src="docs/images/statistics.png" width="230" alt="幻彩希阅读统计页面" /></a></td>
    <td align="center"><strong>关于</strong><br /><a href="docs/images/about.png"><img src="docs/images/about.png" width="230" alt="幻彩希阅读关于页面" /></a></td>
  </tr>
</table>

</details>

## 快速开始

1. **导入书源或本地书**：进入「我的 → 书源与规则 → 书源管理」通过文件、URL、二维码、`legado://` 链接或 Sigma 口令导入书源；也可在书架直接导入本地 TXT / EPUB / PDF / CBZ / ZIP 文件。
2. **搜书与阅读**：在书架顶部点击搜索查找书籍（支持分组/单源范围筛选与同书多源合并），加入书架后即可开始阅读。
3. **阅读页常用操作**：点击屏幕中央呼出菜单，可调整排版、主题、翻页方式、简繁转换、音量键翻页、书签与语音朗读，也可在「更多」中进行词典查词、全书搜索、单章换源或切换本章净化规则。
4. **WebDAV 同步与迁移**：进入「我的 → 文件与存储 → 备份与恢复」配置 WebDAV（支持坚果云等），可双向同步阅读进度，或直接恢复 Android 阅读导出的 `backup*.zip` 备份包。
5. **电脑看书与 Wi-Fi 传书**：手机与电脑连接同一 Wi-Fi 后，进入「我的 → 文件与存储 → Web 服务（电脑看书/传书）」开启服务，在电脑浏览器打开地址或扫码即可看书、搜书并拖拽传书（开启期间请保持应用在前台）。

## 书源说明

幻彩希阅读仅提供书源解析、书籍管理和阅读功能，**不提供、内置或分发网络书源**。在线书籍正文、封面、简介及订阅内容均由第三方网站提供，版权归原作者或合法权利人所有。请仅在合法授权范围内使用并支持正版阅读。

> **兼容边界说明**：受 iOS 平台机制差异影响，极少数依赖特定 Android 接口的复杂 JavaScript 书源、多步滑块验证码或 DRM 加密电子书可能存在兼容差异，具体版本变动详见 [更新日志](CHANGELOG.md)。

## 上游致谢

本项目基于 [Aminark](https://github.com/Aminark) 开源的 [legado-ios](https://github.com/Aminark/legado-ios)（以及上游 [LegadoTeam/legado](https://github.com/LegadoTeam/legado)）进行二次开发与维护，感谢原作者及开源社区的贡献。

## 反馈与贡献

遇到问题或有功能建议，欢迎提交 [Issue](https://github.com/hcx1002/legado-ios/issues) 或 Pull Request，详情见 [贡献指南](CONTRIBUTING.md)。反馈前请先去除日志和书源规则中的账号、Cookie、Token 等个人敏感信息。

## 开源许可

本项目采用 **GNU GPL v3** 许可协议，详见 [LICENSE](LICENSE)；第三方组件与材料许可声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
