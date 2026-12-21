# 叠号群聊（iOS 壳）

SwiftUI + WKWebView 打开自家群聊服务器网页（服务器根路径 `/`，登录令牌在网页里填）。

- 首次打开填服务器地址（如 `https://group.example.com`），存 UserDefaults，之后直接进网页。
- 右上角小齿轮改地址 / 刷新 / 清除地址，不挡网页。
- 默认 websiteDataStore：localStorage、Cookie 持久，关掉 App 再开登录还在。
- 网页图片上传走系统相册/拍照选择（权限文案在 Info.plist）；下拉刷新；打不开时有错误卡可重试或改地址。
- App 名「叠号群聊」，bundleId `com.xiaomu.MuseGroup`，iOS 17+。
- 图标（微信绿底白色气泡）和启动图由 `scripts/make_icon.py` 自己画生成，PNG 不进仓库，打包前在 CI 里生成。

## 构建

XcodeGen：`xcodegen generate` 后打开 `MuseGroup.xcodeproj`。

仓库里放在 Taboio/plugin-market-ios 的 `muse-group-build` 分支子目录 `muse-group/`，
workflow `.github/workflows/build-muse-group.yml`（macos-15-intel）产出两个 artifact：
未签名 IPA `MuseGroup-unsigned` 和模拟器 `MuseGroup-simulator`（.app）。
