# AI 检测 · 第三版

- **图片**：相册选图或拍照 → Sightengine 检测 → AI 生成概率
- **文字 · AI 检测**：粘贴文章/帖子（至少 255 字）→ AI 生成概率
- **文字 · 查重**：至少 100 字 → 在公开网页上比对 → 重合度 + 重合最多的来源链接

文字功能经过自己的 Supabase 服务器（`supabase/functions/detector`），Copyleaks 账号只放在服务器上。
安卓和 iOS 共用一套 Flutter 代码。

## 安装到安卓手机
每次推送代码，GitHub 会自动编译。打开仓库的 Releases 页面，下载最新的 `AIDetector.apk`，在手机上安装（需要允许"安装未知来源应用"）。

## 第一次使用
1. 图片：去 sightengine.com 注册，在后台拿到 `API user` 和 `API secret`
2. 打开 APP，点右上角的钥匙图标填好并保存（只保存在手机上）
3. 底部切换"图片 / 文字"开始检测（文字功能要先按下面配好服务器）

## 服务器（文字检测用，一次性设置）
在仓库 **Settings → Secrets and variables → Actions** 添加 4 个 secret：

| 名字 | 哪里拿 |
|---|---|
| `SUPABASE_PROJECT_REF` | Supabase 项目网址 `https://xxxx.supabase.co` 里的 `xxxx`（可以和信号地图共用一个项目） |
| `SUPABASE_ACCESS_TOKEN` | supabase.com → 右上角头像 → Account → Access Tokens → Generate |
| `COPYLEAKS_EMAIL` | Copyleaks 注册邮箱 |
| `COPYLEAKS_KEY` | copyleaks.com → API Dashboard → API key |

加好后到 **Actions** 页，先运行 "Deploy server (Supabase)"（自动建表、部署函数），再运行 "Build APK"。之后改 `supabase/` 里的代码会自动重新部署。

## 自己在电脑上运行（可选）
    flutter create . --platforms=android,ios --org com.franke --project-name ai_detector
    flutter run

## 已知限制
- 社交媒体压缩过的图，检测会变难，结果更容易落在"不太确定"
- 现在用的是 GitHub 默认的临时签名，以后换签名后需要卸载重装
- 苹果版需要 Mac + Xcode 才能装到 iPhone 上
- 下一步：读取图片自带的 C2PA / 元数据标记（第一层检测）
