# 测音响 SpeakerTest

一个以低频驻波测试为主、兼顾音响/耳机测试的 iOS 小工具，用 AVAudioEngine 实时合成声音，不依赖音频文件。打包为未签名 IPA，通过 SideStore / LiveContainer 侧载使用。

## 功能

- **纯音测试（低频精细调节）**：对数滑杆主调节区为 20Hz – 1000Hz，播放中实时生效；数字输入框可填到 20000Hz。支持 ±0.5Hz、±1Hz、±5Hz 微调，以及 ÷2、×2。默认频率 49Hz
- **房间共振参考预设**：40、50.4、60.2、61.3、75、100.9、120.4、122.5、150Hz 一键切换。按房间 3.4m × 2.85m × 2.8m 估算：50.4/100.9Hz 对应 3.4m 长边，60.2/120.4Hz 对应 2.85m 宽边，61.3/122.5Hz 对应 2.8m 层高；宽边与层高共振都接近 60Hz，会形成双重共振、放大更明显。实际以现场扫频和移动位置对比为准
- **扫频模式**：默认 20→200Hz、30 秒，适合找低频驻波峰值；起止频率用对数滑杆在 20–1000Hz 内精细调节，时长 5–60 秒，对数扫频循环播放
- **粉红噪声 / 白噪声**：测音响均衡和左右声道一致性
- **声道测试**：左 / 右 / 双声道切换，交替模式每秒轮换左右，方便分辨哪边在响
- **音量控制**：默认 20% 低音量，带防刺耳提醒
- **驻波测试说明卡片**：界面内说明贴墙/墙角最响、房间中间最弱的移动对比方法

## 驻波测试方法

播放 40–150Hz 纯音或默认的 20→200Hz 扫频，在房间里慢慢移动位置对比：贴墙、墙角通常最响，房间中间通常最弱。某个频率在墙角明显轰头、到中间又变弱，就是房间驻波在放大。床头和听音位置尽量避开最响的墙角/贴墙点。

## 使用提醒

- 高频和大音量很刺耳，可能伤耳朵和音响。先把音量调小再播放，慢慢往上加
- 低频（50Hz 以下）大音量可能损坏小音响喇叭
- 手机自带喇叭放不出真正的低频，测低音请连音响或耳机

## 构建

工程用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 定义（`project.yml`），GitHub Actions 自动打包：

1. 推送到 `main` 分支或在 Actions 页面手动触发 `Build SpeakerTest IPA`
2. 工作流在 macos-latest 上用 XcodeGen 生成工程，`xcodebuild` 未签名构建（`CODE_SIGNING_ALLOWED=NO`）
3. 打包成 `SpeakerTest.ipa`，上传为 Actions artifact，并附到以构建日期时间命名的 Release

本地构建（需要 Mac + Xcode）：

```sh
brew install xcodegen
xcodegen generate
open SpeakerTest.xcodeproj
```

## 侧载安装

1. 从 GitHub Release 或 Actions artifact 下载 `SpeakerTest.ipa`
2. 用 SideStore / LiveContainer 导入安装（未签名 IPA，靠侧载工具签名）
3. 部署目标 iOS 17+，Bundle ID：`com.ummooyaa.speakertest`
