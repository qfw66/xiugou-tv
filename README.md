# 修狗TV（xiugou-tv）

一款面向 Windows 的桌面影视聚合播放客户端。

<p align="center">
  <img src="assets/icons/app_icon.png" width="128" alt="修狗TV 图标">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/平台-Windows%20%2F%20Mac-0078D4" alt="平台">
  <img src="https://img.shields.io/badge/版本-1.6.0-2ea44f" alt="版本">
  <img src="https://img.shields.io/badge/许可证-GPL--3.0-blue" alt="许可证">
  <a href="https://linux.do" target="_blank">
    <img src="https://img.shields.io/badge/LINUX-DO-blue" alt="社区">
  </a>
  <a href="https://t.me/+Z-8NGECyhdkzMDVl" target="_blank">
    <img src="https://img.shields.io/badge/TG群组-点击加入-blue" alt="TG">
  </a>
  <a href="http://qm.qq.com/cgi-bin/qm/qr?_wv=1027&k=VSWhghwvdB4F5lcQIxg3upTLWUxiKM44&authKey=1uRA6fyah9OH9e9Qd%2BL18uHlDO9m6Kcm0IVHAWPoR9yqXywtRgjC83EItHLe4IkG&noverify=0&group_code=906197618" target="_blank">
    <img src="https://img.shields.io/badge/Q群-点击加入-blue" alt="QQ">
  </a>
</p>


## 简介

修狗TV 是一款运行在 Windows 10/11 x64 上的桌面影视客户端。导入你自己的影视配置后，就可以在同一套界面里浏览分类、搜索剧集、选集播放，并随时切换到电视直播。

播放内核基于 libmpv（media_kit），提供硬件解码、多轨切换、倍速与断点续播。解析层内置 JVM 运行时，可直接运行既有生态的 spider 插件，因此你现有的站点配置基本可以原样复用。

软件本身不提供任何内容源，播放内容来自你自行添加的配置。

## 核心亮点

- 点播与直播共用一套界面：分类浏览、全局搜索、选集播放、频道切换与 EPG 节目单。
- libmpv 播放内核：D3D11VA / DXVA2 硬件解码，0.5–3.0 倍速，音轨 / 视轨 / 字幕轨切换。
- 导入既有影视配置与兼容的 spider 插件，无需迁移内容源。
- 播放失败自动换线，也可手动切线路；片头片尾可按时长跳过。
- 历史、收藏与各项偏好支持一键备份与恢复。

## 功能特性

### 内容源与配置

- 支持Tvbox影视配置 JSON、多仓清单与 CMS 资源站清单导入，多仓可指定具体仓库。
- 站点中的相对地址（api / ext / jar）自动还原，支持远程与本地文件。
- 站点自检：逐个体检站点，给出分类数量与可用性结论。
- 「添加配置源 → 导入本地文件…」可选择配置文件或猫源 ZIP。包内至少各有一个 JSON 和 JAR 即满足文件要求，支持自定义文件名和子目录。
- 支持猫源 Node、Python、道长 T3 PHP 脚本与 T4 HTTP 接口，以及 XPTV、NowShowTime、drpy2 等订阅格式。Windows 包自带对应运行时。
- 影视源和直播源分别支持分类、备注与批量移动。支持网页验证的站点可用独立浏览器资料完成验证后重试。
- 多仓配置可在主配置菜单内直接挑选子源；导入频道清单可转到直播，可信的本地 Python 站源文件可在确认后导入。

### 点播

- 重做 UI，统一首页、片库、直播和「我的」入口；片库支持按站点浏览并快速回到顶部。
- 分类页滚动到底自动加载下一页并增量追加，直到该分类取完；页码按站点声明推进，遇到不响应翻页的站点会自行收住而不是空转。
- 全局搜索逐站显示结果，标题更贴近关键词的结果优先，可按站点筛选。聚合搜索站点按配置保存；取消全部勾选会暂停该配置的聚合搜索。
- 首页「今日焦点」展示推荐影片，可点「搜索片源」查找播放来源；片库支持按分类、地区和年份筛选，也可点「评分盲开」挑片。
- 首页「继续观看」可从上次位置续播。卡片优先显示退出播放时保存的画面；没有可用快照时，显示播放历史中的影片海报。历史记录保留条数可配置（30–500，默认 150）。
- 影片详情页可切换线路、选择集数并查看更新进度。在「设置 → 外观 → 影片详情」开启 TMDB 在线资料后，还可查看评分、演职员和分集剧照；资料缺失不影响使用站源选集播放。
- 可从影片详情查找其他站点的同片候选。匹配不能确认同片时，不借用另一部作品的资料。

### 直播

- 在「设置 → 直播源」导入 TXT、M3U、M3U8 或 JSON 频道表，同一路径再次导入可刷新频道。
- 频道可按直播源及分组浏览、搜索；全屏播放时也能切换直播源。
- EPG 节目单：查看频道当前与后续节目。
- 播放画面中部偏左（含中线）滚轮上滚上一台、下滚下一台，右侧仍调节音量。

### 播放器

- libmpv 内核，支持 D3D11VA、D3D11VA（拷回模式）、DXVA2 硬件解码，并显示硬解状态。
- 倍速菜单提供 0.5–3.0 倍速，同片切集、换线和刷新可保留手选倍率。可调音量与画面缩放，还可在画面左上角显示实际分辨率。
- 点播弹幕可按片名、集数手动匹配；可在设置里选择已配置的备用接口，也可以自己填一个弹幕服务地址（「设置 → 播放器与解码 → 弹幕 → 自定义接口」，形如 `https://主机/令牌`）。自定义接口默认「自动识别」协议：自部署的 LogVar Danmu API（FongMi `/danmaku`）与弹弹play V2（`/api/v2/…`）两种部署都能直接用。
- 视频轨、音轨、字幕轨切换，支持关闭字幕；音轨/字幕菜单按真实引擎选择更新。
- mpv 文本字幕可按 75%、100%、125%、150%、200% 调整字号并恢复默认；位图字幕及 Media Foundation 不提供此字号能力。
- mpv 可从系统文件选择器挂载 SRT、ASS、SSA、VTT，取消、坏文件及换片不会串用上一片字幕。
- 片头 / 片尾跳过，按毫秒精确配置。
- 可手动或自动换线；同站线路耗尽后尝试跨站恢复需另行开启，不会把登录、超时或连接错误当成空线路。
- 键盘快捷键与鼠标操作并行。
- 播放/暂停/缓冲期间维持伴随服务租约，代理异常时有界恢复，保留播放位置。
- 点播自然结束后自动切下一集，可在「设置 → 播放器与解码」关闭；点播失败后可直接重选线路与剧集。
- mpv 为默认内核，支持调节视频亮度。播放器可显示播放信息；可选内核能否切换取决于系统、随包组件和媒体来源。

### 界面与交互

- 通过顶栏在首页、片库、直播和「我的」之间切换，按 `Ctrl + K` 可聚焦搜索框。
- 保留窄窗、全屏、画中画、键盘导航和减少动效设置；全屏切直播源后仍可回到原窗口。
- 支持深色 / 浅色 / 跟随系统三档主题，可自定义壁纸。
- 记忆窗口大小与位置，并限制最小窗口尺寸。
- 系统开启减少动画时，首页停止自动轮播。
- 「设置 → 通用」的网络选项提供应用内 HTTP 代理：可沿用原策略、直连、读取 Windows 手动代理或填写自定义地址；本机伴随服务不经代理。

### 媒体与数据

- 媒体直链、本地文件与 WebDAV 目录均可直接浏览播放（不支持磁力链）。
- WebDAV 支持保存最多 20 个连接；凭据由当前 Windows 用户加密保护，不进入普通备份。
- 数据目录可自行指定并迁移，启动前校验写入权限。
- 备份与恢复覆盖历史、收藏与偏好设置，恢复后自动重启生效。

## 下载与升级

适用于 Windows 10 / 11 x64，随包提供 Java、Node、Python、PHP 和媒体运行时。安装版与便携版从 [GitHub Releases](https://github.com/qfw66/xiugou-tv/releases/latest) 获取，摘要以该次发行附带的 SHA256SUMS 为准。

安装版请先完全退出旧程序再运行安装向导；便携版解压到新的可写目录后运行 `xiugou_tv.exe`。升级前在旧版设置中导出备份，记下实际资料目录并退出；确认配置、历史、收藏和偏好正常前，保留旧目录与备份。

随包组件及其分发材料见 [第三方许可](THIRD_PARTY_LICENSES.md)。

## 界面截图

### 首页

<p align="center">
  <img src="assets/snapshot/home.png" alt="首页的今日焦点展示《循环街区》，下方的继续观看卡片标有集数和剩余时间" width="900">
</p>

<p align="center">在「今日焦点」点「搜索片源」查找推荐影片，或从下方的「继续观看」接着看。</p>

### 片库

<p align="center">
  <img src="assets/snapshot/video.png" alt="片库的海报网格，上方可选择站点、分类、地区、年份和排序方式" width="900">
</p>

<p align="center">选好站点和分类后，可按地区或年份筛选，再按时间、人气或评分排序。右上角可切换网格和列表。</p>

### 影片详情

<p align="center">
  <img src="assets/snapshot/video_details.png" alt="《两京十五日》详情页，上方是评分、简介和播放按钮，下方是线路和分组选集" width="900">
</p>

<p align="center">在「选集」中切换线路和集数；「其他站点」可查找同片片源，旁边还可查看演职员、短评和相似推荐。</p>

### 播放历史

<p align="center">
  <img src="assets/snapshot/history.png" alt="「我的」页面按日期展示播放历史、观看进度，以及点播和直播收藏入口" width="900">
</p>

<p align="center">打开「我的」查看播放历史，点击影片卡片即可续播。右上角可开启无痕浏览或清空历史。</p>

## 从源码构建

弹幕与共享跳过片段依赖维护者自部署的在线服务。共享跳过片段直接用源码构建时不会出现（其余功能不受影响）；
弹幕入口一直在「设置 → 播放器与解码 → 弹幕」，不配地址就不发任何请求，填上自己的弹幕服务地址（「自定义接口」）就能用，不需要重新打包。
也可以按 [开发者指北](DEVELOPER_GUIDE.md) 部署服务并在构建时配置 `config/app.env`，让弹幕作为内置接口出现。
普通用户直接下载 Releases 安装包即可，无需任何配置。

从源码制作 Windows 完整包时，`companion/noderuntime/node.exe` 使用 Node.js 24.19.0 的 Windows x64 官方二进制，SHA-256 见 `companion/noderuntime/provenance.json`。PHP 可用 `scripts/setup_php_runtime.ps1` 准备。已有同版本便携包的开发者也可在校验 ZIP 后，将包内 `companion/dist/` 的 `noderuntime`、`phpruntime`、`pyruntime` 分别复制到源码的 `companion/`，将 `runtime/jre` 复制到源码的同名位置。

## 上游来源

本项目的产品形态与交互参考了 FongMi 系列（[FongMi/TV](https://github.com/FongMi/TV)）以及 TVBox / CatVod 生态的既有实现，解析层遵循 CatVod spider 契约，以便直接运行既有插件。感谢这些项目及其贡献者长期的开源工作。

播放基于 [media_kit](https://github.com/media-kit/media-kit)（libmpv）；部分兼容能力借助 [unidbg](https://github.com/zhkl0228/unidbg) 与 [dex2jar](https://github.com/pxb1988/dex2jar) 实现。

安装目录的 `licenses/THIRD_PARTY_LICENSES.md` 列出第三方组件的来源与许可。项目从 v1.1.0 起对新贡献采用 DCO 签名。感谢 @digiprospector 修复音轨和字幕的选中状态，并贡献聚合搜索站点选择。[PR #21](https://github.com/qfw66/xiugou-tv/pull/21) · [PR #25](https://github.com/qfw66/xiugou-tv/pull/25)

## 许可证

本项目以 GPL-3.0 协议发布，详见 [LICENSE](LICENSE)。

## Star History

<a href="https://www.star-history.com/?repos=qfw66%2Fxiugou-tv&type=date&legend=bottom-right">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=qfw66/xiugou-tv&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=qfw66/xiugou-tv&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=qfw66/xiugou-tv&type=date&legend=top-left" />
 </picture>
</a>
