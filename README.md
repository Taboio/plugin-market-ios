# 插件市场 iOS

苹果风插件市场 App（原生 SwiftUI）：901 个技能、31 个中文分类、中文搜索翻页、
已装列表实时同步、删除键复制话术、深色模式、刷新率自适应（ProMotion 120 跑满）。

## 不锁账号

App 不绑定任何人的 Muse 账号：谁装就连谁自己的 Muse。
首次打开填自己 Muse 生成的 8 位配对码（配对 API），已装列表就显示
各自账号装的技能；未配对不显示已装数量。配对持久保存，用户可解除。
市场技能数据是公共的，每天从 GitHub 抓最新，不依赖任何个人仓库。

## 数据同步（不用重装 App）

- 市场数据：公共上游 skills.json，App 打开/下拉/每 60 秒检查自动拉取
- 已装/动态：配对 API（每人一个配对码，只连自己的 Muse）
- 技能详情：901 全文离线打包；新抓技能走 API 全文缓存接口实时拉全文
- 中文：预翻译中文全文打包进 App（PluginMarket/details-zh.json），中文系统
  详情优先显示中文、可切换原文；901 条中文简介已预译进数据；
  新技能中文全文经 API（lang=zh）拉取缓存。不调系统翻译、不弹语言包下载窗
- App 内带兜底快照 + 离线资源，断网也能看

## 打包

GitHub Actions 自动打包未签名 IPA（macos-15 + XcodeGen）。
图标、启动图和离线配图资源由 `scripts/make_icon.py` 在打包时生成，
安装包约 15-20MB（901 图标 + 31 分类配图 + 22 推荐配图 + 901 全文离线）。

## 每日抓更新

GitHub Actions 定时任务 `.github/workflows/sync-skills.yml` 每天北京时间 07:30
抓 awesome-muse-skills 最新 `skills.json`，跑 `scripts/sync_skills.py` 更新
`data/skills.json`（保留已有中文简介）、分类表和 App 内置兜底快照，
有变化才提交。新技能详情全文由 App 经 API 实时拉取，中文全文走 API 预翻译（lang=zh）。

## 1.4.0（2026-12-20）
- 导入区 Tab：2560 导入技能云端拉取索引缓存、详情点开拉中文全文（plugin-market-api /api/skill?path=...&lang=zh，Workers AI 翻译+D1 缓存），简介批量翻译（/api/translate）。分类归并 16 组中文分类管理。
- 每日新技能自动导入：App 打开自动拉上游 skills.json + skills-imported.json 新列表，不需确认；装到 Muse 才走讲清点头流程。
- 后台更新：GET /api/app-version 返回最新版+说明+下载地址；App 打开检查、弹窗提示，下载 IPA 保存到文件后用爱思助手签名安装。下载走 /api/app-download 代理，网盘 token 只在 Worker secret 不暴露。
- 以后每次打包：IPA 传网盘后 PUT /api/app-version（Bearer 管理令牌，存 plugin-market-api/app-admin.json 600）更新 version/notes/driveKey/size。
- 设置 Tab：版本/build、检查更新、仓库地址（可点开/复制）、配对管理、数据来源、技能/已装数、关于。Tab：推荐/全部/导入区/已装/设置；使用方法在首页精选卡按钮单独页。
- 详情页统一预览样机样式：返回+分类、大图标+名+分类·来源、整宽蓝色获取按钮、中文全文/看原文分段切换。
