# GitHub Trending Explainer

English | [Chinese](README.zh-CN.md)

A macOS app that picks the 10 GitHub projects gaining the most stars today and has Claude explain each one in plain language: what it does, who it is for, and how it could make money. Users can ask follow-up questions and turn any explanation into a vertical explainer video with one click.

The app runs in English or Chinese, switchable from the toolbar; explainer videos are available in Chinese mode. AI features run through Claude Code on the local machine, using the user's signed-in Claude subscription.

## Features

- **Today's Top 10**: ranked by stars gained today
- **Plain-language explanations**: one-line summary, simple explanation, an analogy, target users, monetization ideas, and risks
- **Follow-up questions**: ask anything about a project; Claude searches the web to answer
- **Daily history**: every day's list and explanations are saved for later reading
- **Explainer videos** (Chinese mode): 9:16 vertical Chinese videos with narration, subtitles, music and animated visuals

## Installation

Requirements:

- macOS 14 or later
- [Claude Code](https://claude.com/claude-code), signed in to a Claude subscription (running `claude` in Terminal starts a chat)
- Xcode Command Line Tools: `xcode-select --install`

```bash
git clone https://github.com/carolinedev99/github-trending-explainer.git
cd github-trending-explainer
./build_app.sh
```

The app is built at `dist/GitHub Trending Explainer.app`; drag it into Applications. On first launch, right-click it in Finder and choose Open.

For video generation, also install:

```bash
brew install ffmpeg
pip install edge-tts
```

## Usage

| Action | How |
|---|---|
| Switch language | EN / ZH switch in the toolbar |
| Fetch today's list | ↻ in the toolbar, or ⌘R |
| Show only fresh projects | "Hide already listed" above the sidebar |
| Ask a follow-up | Input box at the bottom of the detail view, ⌘↩ to send |
| Browse past days | Calendar button in the toolbar |
| Switch model | Model picker in the toolbar (Sonnet / Opus / Haiku) |
| Text size | ⌘+ / ⌘- / ⌘0 |

After fetching, Claude analyzes 3 projects at a time, about 20–60 seconds each. Analyzed projects are cached and appear instantly on later fetches.

## How the list is built

The list combines two sources:

1. **GitHub Trending (today)**: stars gained today come from the numbers on the Trending page.
2. **Active high-star projects this month**: GitHub search finds the most-starred projects with code pushed in the last 30 days. Their stars today are estimated from recent star activity, shown as "~ +928" with a green "Active this month" tag.

After merging, removing duplicates and filtering out star-farming and cracking/cheat repositories, projects are ranked by stars gained today and the top 10 are kept. Each project is tagged "New" on its first day in the list, or with an "N-day streak" when it stays on the list day after day.

**Hide already listed** shows only projects that have never been on an earlier day's list. The 10 places are filled from a wider pool of about 140 candidates:

- **Language Trending pages** for Python, TypeScript, JavaScript, Go, Rust, Java, C++ and Swift, with the real stars gained today
- **New this month**: the most-starred projects created in the last 30 days, with stars per day averaged since creation

GitHub's public API allows 60 requests per hour; each refresh uses about 26.

## Explainer videos

Switch to Chinese mode (ZH) and use the video card on a project's detail page to generate a vertical Chinese video of about 3 minutes:

- **Narration**: reads the full explanation word for word, automatically checked against the original text
- **Visuals**: Claude designs a visual for each part: number cards, comparisons, checklists, step flows, bar charts, original vector illustrations, plus the project's real GitHub page and README screenshots
- **Audio**: Edge TTS voice (Xiaoyi), word-synced subtitles, background music and transition sounds; music placed in `~/Movies/GitHub Trending Videos/Background Music/` is used first
- **Output**: `.mp4` video, `.srt` subtitles, `.md` storyboard notes and `.storyboard.json` in `~/Movies/GitHub Trending Videos/`

Each video uses 1 Claude call and takes about 8–10 minutes to render. Edge TTS uses Microsoft Edge's read-aloud service; the app can also switch to the built-in macOS voice.

## Data

| Content | Location |
|---|---|
| Daily lists, explanations, follow-ups | `~/Library/Application Support/TrendBot/reports/` (Chinese) and `reports/en/` (English) |
| Videos | `~/Movies/GitHub Trending Videos/` |

The app connects only to github.com and api.github.com; Claude sign-in is managed by Claude Code.

## Development

```bash
# Rebuild the app
./build_app.sh

# Fetch the list only, to check ranking and estimates
.build/release/TrendBot --fetchtest

# Fetch, analyze #1 and ask one follow-up
.build/release/TrendBot --selftest

# Make a video for a project in the latest daily list
TRENDBOT_REPO=owner/name .build/release/TrendBot --videotest
```

Environment variables for video debugging:

| Variable | Effect |
|---|---|
| `TRENDBOT_STORYBOARD=file.storyboard.json` | Reuse an existing storyboard |
| `TRENDBOT_PREVIEW=dir` | Render one still per scene |
| `TRENDBOT_CLIP=seconds` | Render only the first N seconds |

## Support

If this tool is useful to you, a coffee helps keep it maintained and new tools coming.

[![Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/carolinedev99/?hidefeed=true&widget=true&embed=true)

## License

[MIT](LICENSE) © 2026 carolinedev99
