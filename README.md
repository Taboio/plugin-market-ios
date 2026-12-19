# 插件市场 iOS

苹果风插件市场 App：901 个技能、31 个中文分类、中文搜索翻页、已装列表与动态实时同步。

## 数据同步（不用重装 App）

App 打开时拉取本仓库 `data/` 下的清单，下拉刷新、停留时每 60 秒检查一次：

- `data/manifest.json`：已装列表、动态、公告页、推荐、中文分类与搜索关键词
- `data/skills.json`：市场 901 技能

雷军装了新技能，只需更新 `data/manifest.json` 的 `installed`（和 `feed`），
用户打开 App 就能看到。加公告页往 `pages` 里加一条即可。
更新 `data/` 不会触发打包（workflow 已 paths-ignore）。

App 内带一份兜底快照 + 本地缓存，断网也能看。

## 打包

GitHub Actions 自动打包未签名 IPA（macos-15 + XcodeGen）。
本地工程由 `project.yml` 生成，图标由 `scripts/make_icon.py` 生成。

## 每日抓更新

GitHub Actions 定时任务 `.github/workflows/sync-skills.yml` 每天北京时间 07:30
抓 awesome-muse-skills 最新 `skills.json`，跑 `scripts/sync_skills.py` 更新
`data/skills.json`（保留已有中文简介）和 `data/manifest.json` 分类表，
有变化才提交。App 打开/下拉/每 60 秒检查时自动拉到新数据，不用重装。
已装列表不走这个任务，雷军装新技能时更新 `installed` + `feed`。
