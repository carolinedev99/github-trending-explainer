# GitHub 热榜解读

[English](README.md) | 中文

一个 macOS 应用：每天挑出 GitHub 上今日新增星标最多的 10 个项目，由 Claude 通俗地讲清楚每个项目做什么、适合谁用、可以怎样变现。看完可以继续追问，也可以一键把解读做成竖屏科普视频。

应用支持英文和中文界面，可在工具栏切换，科普视频在中文模式下使用。AI 部分通过本机的 Claude Code 运行，使用用户已登录的 Claude 订阅额度。

## 功能

- **今日热门 Top 10**：按今日新增星数从高到低排列
- **通俗解读**：一句话介绍、通俗解释、打个比方、适用人群、变现思路、风险提醒
- **追问**：针对任意项目继续提问，Claude 会联网查资料作答
- **历史日报**：每天的榜单和解读都会保存，随时翻看
- **科普视频**（中文模式）：把解读做成 9:16 竖屏视频，带配音、字幕、配乐和动画画面

## 安装

需要：

- macOS 14 或更高版本
- [Claude Code](https://claude.com/claude-code)，并已登录 Claude 订阅账号（终端运行 `claude` 能正常对话即可）
- Xcode 命令行工具：`xcode-select --install`

```bash
git clone https://github.com/carolinedev99/github-trending-explainer.git
cd github-trending-explainer
./build_app.sh
```

应用生成在 `dist/GitHub Trending Explainer.app`，拖进「应用程序」文件夹即可。首次打开时在 Finder 里右键 → 打开。

如果要做视频，再安装：

```bash
brew install ffmpeg
pip install edge-tts
```

## 使用

| 操作 | 方式 |
|---|---|
| 切换语言 | 工具栏的 EN / ZH 切换 |
| 抓取今日榜单 | 右上角 ↻ 或 ⌘R |
| 只看新面孔 | 侧栏上方的「不看上过榜的」 |
| 追问 | 详情页底部输入框，⌘↩ 发送 |
| 查看历史日报 | 右上角日历按钮 |
| 切换模型 | 右上角模型选择（Sonnet / Opus / Haiku） |
| 调整字号 | ⌘+ / ⌘- / ⌘0 |

抓取后 Claude 会同时分析 3 个项目，每个约 20～60 秒。分析过的项目会缓存，再次抓取时直接显示。

## 榜单来源

榜单由两部分合并而成：

1. **GitHub Trending 今日榜**：今日新增星数取自页面上的官方数字。
2. **本月活跃的高星项目**：通过 GitHub 搜索，找出最近 30 天有代码更新、星数最多的项目，今日新增根据仓库最近的加星速度估算，界面上标为「约 +928」并带绿色「本月活跃」标签。

两部分去重、过滤掉刷星和破解外挂类仓库后，按今日新增星数排序，取前 10。第一次上榜的项目标有「新上榜」，连续多天在榜的项目标有「连续上榜 N 天」。

打开「不看上过榜的」后，列表只显示以前从没上过榜的项目，并从约 140 个候选中补满 10 个：

- **分语言 Trending 榜**：Python、TypeScript、JavaScript、Go、Rust、Java、C++、Swift，今日新增为官方数字
- **本月新项目**：最近 30 天创建、星数最多的项目，今日新增按创建以来的日均星数估算

GitHub 公开接口每小时可查询 60 次，每次刷新约用 26 次。

## 科普视频

在中文模式下，点项目详情页的「做成科普视频」，生成一条约 3 分钟的竖屏视频：

- **旁白**：逐字朗读完整解读，生成后自动核对与原文一致
- **画面**：Claude 为每段内容设计画面，包括数字卡片、对比图、清单、流程图、柱状图、原创矢量插画，以及项目真实页面和 README 截图
- **声音**：Edge TTS 配音（晓伊），逐字同步字幕，配乐和转场音效；把自己的音乐放进 `~/Movies/GitHub Trending Videos/Background Music/` 会优先使用
- **输出**：`~/Movies/GitHub Trending Videos/` 下的 `.mp4` 视频、`.srt` 字幕、`.md` 分镜说明和 `.storyboard.json` 分镜文件

每个视频调用 1 次 Claude，渲染约 8～10 分钟。Edge TTS 使用微软 Edge 的朗读服务，也可以在应用里切换为 macOS 自带配音。

## 数据存放

| 内容 | 位置 |
|---|---|
| 日报、解读、追问记录 | `~/Library/Application Support/TrendBot/reports/`（中文）和 `reports/en/`（英文） |
| 视频 | `~/Movies/GitHub Trending Videos/` |

应用只连接 github.com 和 api.github.com，Claude 的登录由 Claude Code 管理。

## 开发

```bash
# 重新打包
./build_app.sh

# 只抓榜单，查看排序和估算
.build/release/TrendBot --fetchtest

# 抓榜单、分析第 1 名并追问一次
.build/release/TrendBot --selftest

# 给最近日报里的某个项目生成视频
TRENDBOT_REPO=owner/name .build/release/TrendBot --videotest
```

视频调试用的环境变量：

| 变量 | 作用 |
|---|---|
| `TRENDBOT_STORYBOARD=文件.storyboard.json` | 复用已有分镜 |
| `TRENDBOT_PREVIEW=目录` | 每个场景渲染一张静帧 |
| `TRENDBOT_CLIP=秒数` | 只渲染开头若干秒 |

## 支持作者

如果这个工具对你有帮助，欢迎请我喝杯咖啡，支持它的维护和更多新工具的开发。

[![Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/carolinedev99/?hidefeed=true&widget=true&embed=true)

## 许可证

[MIT](LICENSE) © 2026 carolinedev99
