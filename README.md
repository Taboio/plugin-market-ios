# 插件市场 iOS

苹果风插件市场 App（原生 SwiftUI）：901 个技能、31 个中文分类、中文搜索翻页、
已装列表实时同步、删除键复制话术、深色模式、刷新率自适应（ProMotion 120 跑满）。

## 不锁账号

App 不绑定任何人的 Muse 账号：谁装就连谁自己的 Muse。
首次打开填自己 Muse 给的清单地址（manifest.json），已装列表就显示
各自账号装的技能；也可以先用示例或演示数据逛。在「怎么装」页可换清单/断开。

清单格式：`installed`（已装）/ `feed`（安装记录）/ `pages`（公告），
每人的 Muse 维护自己的清单推到自己的仓库，App 按填的地址同步。
市场 901 技能数据是公共的，每天从 GitHub 抓最新。

## 数据同步（不用重装 App）

- 市场数据：本仓库 `data/skills.json`，App 打开/下拉/每 60 秒检查自动拉取
- 已装/动态：用户填的清单地址
- App 内带兜底快照 + 离线资源（分类配图、技能图标、推荐技能原文），断网也能看

## 打包

GitHub Actions 自动打包未签名 IPA（macos-15 + XcodeGen）。
图标、启动图和离线配图资源由 `scripts/make_icon.py` 在打包时生成，
安装包约 15-20MB（901 图标 + 31 分类配图 + 22 推荐配图 + 离线原文）。

## 每日抓更新

GitHub Actions 定时任务 `.github/workflows/sync-skills.yml` 每天北京时间 07:30
抓 awesome-muse-skills 最新 `skills.json`，跑 `scripts/sync_skills.py` 更新
`data/skills.json`（保留已有中文简介）和 `data/manifest.json` 分类表，
有变化才提交。更新 `data/` 不触发打包（workflow 已 paths-ignore）。
