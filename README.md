<div align="center">

# 🔊 测音响 SpeakerTest

**一款为低频驻波而生、顺手把音响耳机全测一遍的 iOS 小工具**

[![Version](https://img.shields.io/badge/版本-1.4.0-blue)]()
[![Platform](https://img.shields.io/badge/平台-iOS%2017%2B-lightgrey)]()
[![License](https://img.shields.io/badge/原创项目-非%20Fork-green)]()

**[English](#english) · [中文](#中文)**

</div>

---

<a id="english"></a>

## English

**SpeakerTest** is a lightweight iOS speaker test and tone generator app, built to hunt down room-mode bass boom — and to test your speakers, headphones, channels and phase while you're at it.

It started with a mystery: bass from a bar 800 meters away boomed only inside my bedroom — inaudible on the ground floor, impossible to sleep through upstairs. The culprit was room modes (standing waves) amplifying the low frequencies. So I built this app to find exactly which frequencies resonate in the room, where the quietest spot is, and to run a full set of speaker and headphone tests.

All sound is synthesized in real time with AVAudioEngine — no audio files, and the IPA is only tens of KB.

### Features

- 🎵 **Tone generator** — 20Hz–20kHz sine wave, with fine low-frequency control (log slider, ±0.5Hz steps) and room-mode presets
- 📈 **Frequency sweep** — slow sweeps (default 20→200Hz / 30s) to find standing-wave peaks
- 🎧 **Binaural beats** — independent left/right frequencies with live beat-frequency readout and brainwave band detection
- 🧠 **Monroe-style brainwave bands** — Delta / Theta / Alpha / Beta / Gamma ranges with adjustable carrier (100–400Hz) and beat frequency, plus sleep / meditation / relaxation / focus presets
- 🌈 **Noise generator** — white, pink, brown, blue, violet and grey noise, loudness-normalized
- 🔇 **Anti-phase cancellation** — adjustable-frequency (default 61Hz) sine wave with 0–360° phase and gain control to manually null out room-mode boom at your listening spot
- 🏟️ **Speaker test suite** — bass extension test (20–200Hz sweep + spot frequencies), instrument bass (bass guitar E1 41.2Hz, piano A0 27.5Hz, organ 32Hz, kick drum, 808), DJ/stage tests (pink noise calibration, 1kHz reference, L/R channel identification, phase test, full-range sweep), room-mode test, and looping synthesized demo clips (deep bass drop, double bass pluck, bass voice, stereo instrument placement, live drum kit, 808 groove, string ensemble)

### Room mode test

Play a 40–150Hz tone or a 20→200Hz sweep and walk around the room: loudest at walls and corners, weakest in the middle. A frequency that booms in the corner but fades in the center is a room mode at work. Calculate your own room modes with **frequency = 343 ÷ (2 × dimension)** for length, width and height.

### Install

Download the unsigned `SpeakerTest.ipa` from **Releases** and sideload it with LiveContainer or SideStore. Requires iOS 17+.

**Keywords:** speaker test, tone generator, binaural beats, room mode, bass test, frequency sweep, noise generator, subwoofer test, headphone test, standing wave

---

<a id="中文"></a>

## 中文

> 夜里 800 米外的酒吧低音，偏偏只在我的房间里轰——一楼听不见，房间里睡不着。
> 查完才知道是房间驻波在放大。于是自己做了这个 App：先测清房间哪个频率在共振、哪个位置最安静，再顺手把音响、耳机、声道、相位全测一遍。
>
> 所有声音由 AVAudioEngine 实时合成，不依赖任何音频文件，IPA 只有几十 KB。

---

## ✨ 功能总览

七大模式并列，点开即用：

| 模式 | 干什么的 | 亮点 |
|---|---|---|
| 🎵 **纯音** | 20Hz–20kHz 正弦波 | 低频区 20–1000Hz 对数滑杆精细调节，±0.5Hz 微调，房间共振预设一键切换 |
| 📈 **扫频** | 频率缓慢滑动 | 默认 20→200Hz / 30 秒，专找驻波峰值；起止频率、时长可调 |
| 🎧 **双耳节拍** | 左右耳不同频率 | 左右耳分别调节，实时显示差频及所属脑波区间，差频预设 2/4/6/10Hz |
| 🧠 **门罗脑波** | 脑波区间调节 | 五大区间（见下表），区间内差频自由调，载波 100–400Hz |
| 🌈 **噪声** | 六种颜色噪声 | 白 / 粉红 / 棕 / 蓝 / 紫 / 灰，响度归一化，防爆音 |
| 🔇 **反相抵消** | 同频正弦波抵消驻波轰鸣 | 频率默认 61Hz 可微调 ±0.1Hz，相位 0–360° 平滑调节，抵消音量独立，带房间共振预设 |
| 🏟️ **音响测试** | 子项目列表，点哪个测哪个 | 低音下潜、乐器低频、DJ 舞台测试、房间驻波、试音模拟片段 |

播放时顶部卡片有**真实波形 + 频谱**：左右声道实际输出样本绘制的包络波形（青=左、粉=右，带过零触发和峰值 dB 显示），下方 32 频段对数频谱柱（20Hz–16kHz，低频段细化），根据实际声音情况实时变化，停止即静止。界面是普通 iOS 系统风格，轻量不卡。

### 🧠 门罗脑波五区间

| 区间 | 中文 | 差频范围 | 状态 |
|---|---|---|---|
| Delta | 德尔塔 | 0.5–3Hz | 深层睡眠 |
| Theta | 西塔 | 4–7Hz | 深层冥想 / 做梦 |
| Alpha | 阿尔法 | 8–13Hz | 视觉化 / 冥想 |
| Beta | 贝塔 | 14–40Hz | 清醒 |
| Gamma | 伽玛 | 40–100Hz | 注意力非常集中 |

内置预设：睡眠（载波100Hz·差频2Hz）、冥想（200Hz·6Hz）、放松（200Hz·10Hz）、专注（200Hz·18Hz）。戴耳机效果最好，立体声音响也可以，只是差频感知弱一些。

### 🌈 六种噪声

| 噪声 | 特点 | 用途 |
|---|---|---|
| 白噪声 | 各频段能量均匀 | 测高频、声道一致性 |
| 粉红噪声 | 听感均衡 | 测均衡、助眠掩盖 |
| 棕噪声 | 低频最重，像瀑布雷声 | 助眠、掩盖低频噪音 |
| 蓝噪声 | 高频偏多 | 测高音单元 |
| 紫噪声 | 高频极端 | 小音量测高频延伸 |
| 灰噪声 | 等响曲线加权，各频段听起来一样响 | 均衡参考 |

### 🏟️ 音响测试子项目

- **低音下潜**：20–200Hz 慢扫 + 20/25/30/35/40/45/50/60/80/100Hz 逐个点播，听音响最低出到多少 Hz、有无失真异响
- **乐器低频**：贝斯吉他 E1 41.2Hz、钢琴 A0 27.5Hz、管风琴 32Hz、底鼓、808 低音，合成模拟真实乐器低频
- **DJ / 舞台测试**：粉红噪声校准、1kHz 参考音、左右声道识别（左 880Hz / 右 1320Hz）、相位测试（同相/反相切换查接线极性）、全频扫频 20–20kHz 查异响
- **房间驻波**：共振频率预设一键播，移动位置对比
- **试音模拟片段**（合成模拟经典试音曲目的效果，非原曲，点哪个循环测哪个）：
  - 🌊 深低音下潜模拟——安静数秒后深低音脉冲砸入，测下潜与控制力
  - 🎻 低音提琴拨弦模拟——测低频质感与琴弦弹性
  - 🎤 男低音 / 人声清唱模拟——测人声厚度与清晰度
  - 🎼 立体声乐器片段——乐器分居左右，测声场定位与分离度
  - 🥁 现场鼓组模拟——测打击力度与速度感
  - 🎹 808 电子低音节奏——测超低频量感
  - 🎻 弦乐群合奏——测中高频细腻度与声场宽度

---

## 🏠 驻波测试说明

以作者房间 3.4m × 2.85m × 2.8m 为例，共振频率为：

| 方向 | 尺寸 | 共振频率 |
|---|---|---|
| 长边 | 3.4m | 50.4 / 100.9Hz |
| 宽边 | 2.85m | 60.2 / 120.4Hz |
| 层高 | 2.8m | 61.3 / 122.5Hz |

宽边与层高尺寸接近，60Hz 附近双重共振叠加，低音特别轰。

**测法**：播放 40–150Hz 纯音或 20→200Hz 扫频，在房间里慢慢移动——贴墙、墙角最响，房间中间最弱。某个频率在墙角轰头、到中间变弱，就是驻波在放大。床头和听音位尽量避开最响的点。

> 算你自己房间的共振：频率 = 343 ÷（2 × 边长）。长、宽、高各算一遍，一倍、两倍频都留意。

---

## 📲 使用方法

1. 到本仓库 **Releases** 页面下载最新版 `SpeakerTest.ipa`（未签名）
2. 用 **LiveContainer** 或 **SideStore** 导入安装（侧载工具会自动签名）
3. 打开「测音响」，连上音响或耳机，先小音量再慢慢加

要求：iOS 17 及以上。Bundle ID：`com.ummooyaa.speakertest`

---

## ⚠️ 注意事项

- 🔊 **先小音量**：高频和大音量很刺耳，可能伤耳朵和音响，慢慢往上加
- 🔇 **低频护喇叭**：50Hz 以下大音量可能损坏小音响喇叭，听到失真异响立刻减小
- 📱 **手机喇叭不算数**：自带喇叭放不出真低频，测低音请连音响或耳机
- 🎧 **双耳节拍戴耳机**：音响外放左右声道在空气里混合，差频感知会弱很多

---

## 🛠️ 构建

工程用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 定义（`project.yml`），GitHub Actions 自动打包：推送 `main` 或手动触发工作流，在 macOS 上未签名构建，IPA 附到 Release。

本地构建（需 Mac + Xcode）：

```sh
brew install xcodegen
xcodegen generate
open SpeakerTest.xcodeproj
```

---

## 📜 版本记录

| 版本 | 内容 |
|---|---|
| **1.4.0** | 新增反相抵消模式：可调频率（默认 61Hz）+ 相位 0–360° + 抵消音量，手动对齐抵消房间驻波 |
| **1.3.2** | 真实波形 + 频谱显示：左右声道实际样本包络波形（过零触发、峰值 dB）+ 32 频段对数频谱柱（低频细化），15fps 读取环形缓冲快照不卡顿 |
| **1.3.1** | 滚动流畅度优化：波形降至 15fps、未播放时静态不重绘、懒加载列表、去卡片阴影 |
| **1.3** | 新增音响测试模式（低音下潜 / 乐器低频 / DJ 舞台 / 驻波 / 八段试音模拟循环片段） |
| **1.2** | App 图标、双耳节拍、门罗脑波独立模式、噪声六色、播放波形动画、界面汉化 |
| **1.1** | 房间实测尺寸 3.4×2.85×2.8m，共振预设精确化（50.4/60.2/61.3…） |
| **1.0** | 首版：纯音低频精细调节、扫频、噪声、声道测试、驻波说明 |

---

<div align="center">

**作者：[Ummooyaa](https://github.com/Ummooyaa)** · 原创项目，非 Fork · 由 Muse 协助开发

为睡个好觉，也为听清好声音 🎶

</div>
