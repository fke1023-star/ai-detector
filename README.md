# AI 检测 · 第二版

- **图片**：相册选图或拍照 → Sightengine 检测 → AI 生成概率
- **文字**：粘贴文章/帖子（至少 255 字）→ Copyleaks 检测 → AI 生成概率
安卓和 iOS 共用一套 Flutter 代码。

## 安装到安卓手机
每次推送代码，GitHub 会自动编译。打开仓库的 Releases 页面，下载最新的 `AIDetector.apk`，在手机上安装（需要允许"安装未知来源应用"）。

## 第一次使用
1. 图片：去 sightengine.com 注册，在后台拿到 `API user` 和 `API secret`
2. 文字：去 copyleaks.com 注册，在 API 设置页拿到 `API key`（配合注册邮箱使用）
3. 打开 APP，点右上角的钥匙图标填好并保存（只保存在手机上）
4. 底部切换"图片 / 文字"开始检测

## 自己在电脑上运行（可选）
    flutter create . --platforms=android,ios --org com.franke --project-name ai_detector
    flutter run

## 已知限制
- 社交媒体压缩过的图，检测会变难，结果更容易落在"不太确定"
- 现在用的是 GitHub 默认的临时签名，以后换签名后需要卸载重装
- 苹果版需要 Mac + Xcode 才能装到 iPhone 上
- 下一步：读取图片自带的 C2PA / 元数据标记（第一层检测）
