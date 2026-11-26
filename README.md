# GitHub 热榜解读（Mac 应用）

每天找出 GitHub 上今日新增星标最多的 10 个项目，让 Claude 用大白话解释每个项目是干什么的、有哪些可落地的变现思路，你可以对任意项目继续追问，还能一键把解读做成竖屏科普视频。

所有 AI 调用都走你本机已登录的 Claude Code（Claude Pro / Max 订阅额度），不需要 API Key，也不产生额外费用。

## 需要准备

- macOS 14 或更高版本
- [Claude Code](https://claude.com/claude-code) 命令行，已登录你的 Claude 订阅账号（终端里运行 `claude` 能正常对话即可）
- Xcode 或 Xcode 命令行工具（用来编译，`xcode-select --install`）
- 只在做视频时需要：
  - ffmpeg（合成视频）：`brew install ffmpeg`
  - edge-tts（免费的自然人声配音，可选）：`pip install edge-tts`。没装时自动改用 macOS 自带的婷婷配音

## 安装

```bash
git clone https://github.com/carolinedev99/github-trending-explainer.git
cd github-trending-explainer
./build_app.sh
```

生成的应用在 `dist/GitHub热榜解读.app`，可以拖进「应用程序」文件夹。应用是本机临时签名的，第一次打开如果被系统拦截，在 Finder 里右键 → 打开。

## 用法

- 点右上角 ↻ 或按 ⌘R 抓取今日榜单，Claude 会同时分析 3 个项目，每个大约 20~60 秒
- 点开某个项目查看解读，在底部输入框追问（⌘↩ 发送），追问时 Claude 可以上网查资料
- 右上角日历按钮可以查看历史日报；模型选择器可以切换 Sonnet / Opus / Haiku
- ⌘+ / ⌘- / ⌘0 调整字号

## 榜单是怎么选出来的

1. **GitHub Trending 今日榜**：抓取整页（GitHub 自己的排序不是按今日新增排的），今日新增星数是 GitHub 给的准确数字。
2. **本月活跃的高星项目**：用 GitHub 搜索找出最近 30 天内有代码更新、总星数最多的项目（排除 Fork 和已归档的），补上热榜没收录、但今天依然涨得很快的老牌项目。
3. **过滤刷星和诈骗仓库**：去掉没有简介的、Fork 比例异常高的，以及名字或简介像破解、外挂、GTA 之类的仓库。
4. 合并去重后，统一**按今日新增星数从高到低**排序，取前 10。

搜索来的项目「今日新增」是**估算值**：GitHub 不登录时查不到每颗星的时间，应用改用公开的仓库动态，按最近的加星速度折算成 24 小时，所以界面上标为「约 +928」，并带有绿色的「本月活跃」标签。一般热度的项目估得很准，特别火的项目会偏高。

GitHub 对不登录的访问每小时限 60 次查询，每次刷新大约用 26 次。额度用完时会自动只显示热榜部分，一小时后恢复。

## 一键做成科普视频

详情页的「做成科普视频」卡片会全自动生成竖屏（9:16）科普视频：

- **旁白**：逐字朗读应用里的完整解读（一句话、通俗解释、打个比方、谁会用它、变现思路、风险提醒），不改写、不删减、不加内容。生成后程序会逐字校验旁白和原文是否一致。
- **画面**：Claude 把解读分成若干场景，为每个场景设计画面，但只负责画面，碰不到旁白文字：
  - 信息图：大数字、两列对比、勾选清单、步骤流程、柱状对比、重点卡片
  - 原创矢量插画：把类比和概念画出来，随旁白一层层出现
  - 真实素材：GitHub 项目页面的推近和标注、README 里的截图
  - 如果 Claude 不可用或某段画面设计不合格，会自动换成简化画面，保证一定能出片
- **声音**：Edge TTS 配音（默认晓伊，语速 +30%，并压缩句间停顿），逐字同步字幕，本地合成的轻快配乐（人声出现时自动压低）和转场音效。把自己的音乐放进 `~/Movies/GitHub热榜视频/背景音乐/` 会优先使用。
- **输出**：在 `~/Movies/GitHub热榜视频/` 下生成 `.mp4` 视频、`.srt` 字幕、`.md` 分镜说明和 `.storyboard.json` 分镜文件。
- **耗时和额度**：每个视频调用 1 次 Claude（1~3 分钟），成片大约 3 分钟，渲染需要 8~10 分钟。

> 注意：Edge TTS 借用的是微软 Edge 浏览器的朗读接口，不是官方开放的服务，可能随时被限制。失效时可以在应用里改用 macOS 自带配音。

## 费用

AI 调用通过本机的 `claude` 命令行完成，用的是你已登录的订阅额度。应用会主动去掉 `ANTHROPIC_API_KEY` 等环境变量，确保不会走按量计费的 API。已经分析过的项目会缓存，重复抓取时不会再分析一遍。

## 数据和隐私

- 日报、解读和追问记录：`~/Library/Application Support/TrendBot/reports/日期.json`
- 视频：`~/Movies/GitHub热榜视频/`
- 应用不保存任何密钥或登录信息，Claude 的登录由 Claude Code 自己管理。应用只访问 github.com 和 api.github.com。

## 开发

修改代码后重新打包：

```bash
./build_app.sh
```

命令行自检：

```bash
# 抓榜单 + 分析第 1 名 + 追问一次
.build/release/TrendBot --selftest

# 只抓榜单、不调用 Claude，核对排序和估算
.build/release/TrendBot --fetchtest

# 给最近日报里的某个项目生成视频
TRENDBOT_REPO=owner/name .build/release/TrendBot --videotest
```

做视频时的调试环境变量：`TRENDBOT_STORYBOARD=某个.storyboard.json` 复用已有分镜（不消耗 Claude 额度）；`TRENDBOT_PREVIEW=目录` 只给每个场景渲染一张静帧，不出完整视频。

## 许可证

[MIT](LICENSE) © 2026 carolinedev99
