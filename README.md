# AI 图片检测 · 第一版

选一张图（相册或拍照）→ 发给 Sightengine 检测 → 显示 AI 生成概率和一句说明。
安卓和 iOS 共用一套 Flutter 代码。

## 安装到安卓手机
每次推送代码，GitHub 会自动编译。打开仓库的 Releases 页面，下载最新的 `AIDetector.apk`，在手机上安装（需要允许"安装未知来源应用"）。

## 第一次使用
1. 去 sightengine.com 注册，免费额度够用，在后台拿到 `API user` 和 `API secret`
2. 打开 APP，点右上角的钥匙图标，填入两个密钥并保存（只保存在手机上）
3. 从相册选图或拍照，看结果

## 自己在电脑上运行（可选）
    flutter create . --platforms=android,ios --org com.franke --project-name ai_detector
    flutter run

## 已知限制
- 社交媒体压缩过的图，检测会变难，结果更容易落在"不太确定"
- 现在用的是 GitHub 默认的临时签名，以后换签名后需要卸载重装
- 苹果版需要 Mac + Xcode 才能装到 iPhone 上
- 下一步：读取图片自带的 C2PA / 元数据标记（第一层检测）
