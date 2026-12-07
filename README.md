# 白鸟社 iOS 客户端（WebView 封装）

把 [白鸟社](https://bainiaoshe.com/) 包装成原生 iOS App：全屏 WKWebView、下拉刷新、侧滑前进后退、深浅色状态栏跟随站内主题、外部链接交给 Safari。

## 产物

GitHub Actions 在 macOS Runner 上编译并打包 **未签名 IPA**，发布在 Releases 页面。

- Bundle ID：`com.bainiaoshe.app`
- 显示名称：白鸟社
- 最低系统：iOS 15.4
- 支持：iPhone / iPad

## 安装（未签名 IPA）

任选一种自签方式：

1. **Sideloadly**（Windows/macOS）：手机连电脑，拖入 IPA，填 Apple ID，开始签名安装。免费账号签名 7 天有效。
2. **AltStore / SideStore**：在手机上刷新签名，同样 7 天。
3. **TrollStore**（iOS 14.0–16.6.1 / 17.0）：直接安装 IPA，永久有效、无需证书。
4. **企业证书工具**（轻松签、全能签等）：导入证书后签装，注意证书风险。

## 本地构建

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project BaiNiaoShe.xcodeproj -scheme BaiNiaoShe -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
mkdir Payload && cp -R build/Build/Products/Release-iphoneos/BaiNiaoShe.app Payload/
zip -qry BaiNiaoShe.ipa Payload
```

## 说明

- 图标在 CI 中从站点 `icon-512.png` 拉取并放大到 1024，站点图标更新后重新跑一次即可。
- 登录状态、阅读进度保存在 WKWebView 的默认网站数据里（Cookie + localStorage），卸载 App 会清空。
