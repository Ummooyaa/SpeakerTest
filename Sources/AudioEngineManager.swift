import AVFoundation
import Combine
import Foundation

/// 声道模式
enum ChannelMode: String, CaseIterable, Identifiable {
    case both = "双声道"
    case left = "左声道"
    case right = "右声道"
    case alternate = "交替测试"

    var id: String { rawValue }
}

/// 声音模式
enum SoundMode: String, CaseIterable, Identifiable {
    case tone = "纯音"
    case sweep = "扫频"
    case binaural = "双耳节拍"
    case monroe = "门罗脑波"
    case noise = "噪声"
    case speakerTest = "音响测试"
    case antiPhase = "反相抵消"

    var id: String { rawValue }
}

/// 噪声颜色（噪声模式的子模式）
enum NoiseColor: String, CaseIterable, Identifiable {
    case white = "白噪声"
    case pink = "粉红噪声"
    case brown = "棕噪声"
    case blue = "蓝噪声"
    case violet = "紫噪声"
    case grey = "灰噪声"

    var id: String { rawValue }

    /// 特点与用途说明
    var desc: String {
        switch self {
        case .white: return "各频段能量均匀，嘶嘶声明显；测音响高频和声道一致性"
        case .pink: return "低频多、高频少，听感均衡；测音响均衡、助眠掩盖"
        case .brown: return "布朗噪声，低频最重，像瀑布/雷声；助眠、掩盖低频噪音"
        case .blue: return "高频多、低频少，嘶声偏尖；测高音单元"
        case .violet: return "高频极端突出，非常尖锐；小音量测高频延伸"
        case .grey: return "按人耳等响曲线加权（近似实现），各频段听起来一样响"
        }
    }
}

/// 音响测试模式的信号类型
enum SpeakerTestSignal {
    case tone        // 纯正弦（低音点频/参考音/驻波预设）
    case harmonic    // 带谐波合成（模拟乐器低音）
    case kick        // 底鼓：音高下滑 + 衰减包络，每秒一击
    case eight08     // 808 低音：长音缓慢衰减，每 2 秒一击
    case pinkNoise   // 粉红噪声校准
    case channelID   // 左右声道识别：左 880Hz / 右 1320Hz 交替滴声
    case phaseTone   // 相位测试：左右同频，右声道可反相
    case sweep       // 对数扫频（低音下潜/全频段）
    case deepBassSim // 试音模拟：安静后深低音脉冲阶梯进入（通用效果，非原曲）
    case doubleBassPluck // 试音模拟：低音提琴拨弦琶音（通用音阶，非原曲）
    case bassVoice   // 试音模拟：男低音人声共振峰合成长音
    case stereoEnsemble // 试音模拟：立体声乐器片段，多乐器左右定位编排（通用编排，非原曲）
    case liveDrums   // 试音模拟：现场鼓组节奏型（底鼓/军鼓/踩镲，通用节奏型）
    case trap808     // 试音模拟：808 电子低音节奏（长低音+电子鼓点，通用节奏型）
    case vocalSolo   // 试音模拟：人声清唱共振峰旋律长音（通用音阶）
    case stringEnsemble // 试音模拟：弦乐群合奏长音和弦（通用和声进行）
}


/// 一帧可视化快照：左右声道波形包络（每列 min/max）+ 32 频段频谱电平（0~1）
struct AudioVisualizationSnapshot {
    let leftMin: [Float]
    let leftMax: [Float]
    let rightMin: [Float]
    let rightMax: [Float]
    /// 32 个对数频段（20Hz–16kHz）归一化电平，低频段细化
    let spectrum: [Float]
    /// 实际输出峰值（dBFS，未做显示增益）
    let peakDB: Double

    static let empty = AudioVisualizationSnapshot(
        leftMin: [Float](repeating: 0, count: 160),
        leftMax: [Float](repeating: 0, count: 160),
        rightMin: [Float](repeating: 0, count: 160),
        rightMax: [Float](repeating: 0, count: 160),
        spectrum: [Float](repeating: 0, count: 32),
        peakDB: -60)
}

/// 音频引擎：用 AVAudioEngine + AVAudioSourceNode 实时合成声音，不依赖任何音频文件。
final class AudioEngineManager: ObservableObject {

    // MARK: - 界面状态（主线程读写，同步一份到音频线程用的变量）

    @Published var isPlaying = false

    @Published var frequency: Double = 49 {
        didSet { audioFrequency = frequency }
    }

    @Published var volume: Double = 0.2 {
        didSet { audioVolume = volume }
    }

    @Published var channelMode: ChannelMode = .both {
        didSet { audioChannelMode = channelMode }
    }

    @Published var soundMode: SoundMode = .tone {
        didSet {
            audioSoundMode = soundMode
            sweepElapsed = 0
        }
    }

    /// 双耳节拍：左声道频率
    @Published var leftFrequency: Double = 200 {
        didSet { audioLeftFrequency = leftFrequency }
    }

    /// 双耳节拍：右声道频率
    @Published var rightFrequency: Double = 210 {
        didSet { audioRightFrequency = rightFrequency }
    }

    /// 双耳节拍差频（节拍频率）
    var beatFrequency: Double { abs(rightFrequency - leftFrequency) }

    /// 门罗脑波（独立模式）：载波频率（左耳基准），与双耳节拍状态互不影响
    @Published var monroeCarrierFrequency: Double = 200 {
        didSet { audioMonroeCarrierFrequency = monroeCarrierFrequency }
    }

    /// 门罗脑波：差频（节拍频率，右耳 = 载波 + 差频）
    @Published var monroeBeatFrequency: Double = 10 {
        didSet { audioMonroeBeatFrequency = monroeBeatFrequency }
    }

    var monroeLeftFrequency: Double { monroeCarrierFrequency }
    var monroeRightFrequency: Double { monroeCarrierFrequency + monroeBeatFrequency }

    /// 噪声模式子模式：噪声颜色
    @Published var noiseColor: NoiseColor = .pink {
        didSet {
            audioNoiseColor = noiseColor
            resetNoiseState()
        }
    }

    /// 音响测试：当前子项目名称/说明（顶部卡片显示）
    @Published var speakerTestName: String = "低音下潜扫频"
    @Published var speakerTestDetail: String = "20–200Hz 缓慢扫频，听最低能出到多少 Hz"

    /// 相位测试：右声道是否反相
    @Published var phaseInverted: Bool = false {
        didSet { audioPhaseInverted = phaseInverted }
    }

    /// 音响测试扫频时长（秒，低音下潜/全频段共用）
    @Published var speakerTestSweepDuration: Double = 30 {
        didSet { audioTestSweepDuration = speakerTestSweepDuration }
    }

    @Published var sweepStartFrequency: Double = 20 {
        didSet { audioSweepStart = sweepStartFrequency }
    }

    @Published var sweepEndFrequency: Double = 200 {
        didSet { audioSweepEnd = sweepEndFrequency }
    }

    @Published var sweepDuration: Double = 30 {
        didSet { audioSweepDuration = sweepDuration }
    }

    /// 反相抵消：抵消频率（默认房间层高共振约 61Hz）
    @Published var antiFrequency: Double = 61 {
        didSet { audioAntiFrequency = antiFrequency }
    }

    /// 反相抵消：相位偏移（度，0–360，默认 180° 反相）
    @Published var antiPhaseDegrees: Double = 180 {
        didSet { audioAntiPhaseTarget = antiPhaseDegrees * Double.pi / 180 }
    }

    /// 反相抵消：抵消音量增益（0–1，与主音量相乘）
    @Published var antiVolume: Double = 0.6 {
        didSet { audioAntiVolume = antiVolume }
    }

    // MARK: - 音频线程状态

    private var audioFrequency: Double = 49
    private var audioVolume: Double = 0.2
    private var audioChannelMode: ChannelMode = .both
    private var audioSoundMode: SoundMode = .tone
    private var audioNoiseColor: NoiseColor = .pink
    private var audioLeftFrequency: Double = 200
    private var audioRightFrequency: Double = 210
    private var audioMonroeCarrierFrequency: Double = 200
    private var audioMonroeBeatFrequency: Double = 10
    private var audioSweepStart: Double = 20
    private var audioSweepEnd: Double = 200
    private var audioSweepDuration: Double = 30
    private var audioTestSignal: SpeakerTestSignal = .sweep
    private var audioTestFrequency: Double = 50
    private var audioTestSweepStart: Double = 20
    private var audioTestSweepEnd: Double = 200
    private var audioTestSweepDuration: Double = 30
    private var audioPhaseInverted: Bool = false
    private var audioAntiFrequency: Double = 61
    private var audioAntiPhaseTarget: Double = Double.pi
    private var audioAntiPhaseCurrent: Double = Double.pi
    private var audioAntiVolume: Double = 0.6
    private var testElapsed: Double = 0

    private var phase: Double = 0
    private var phaseLeft: Double = 0
    private var phaseRight: Double = 0
    private var sampleTime: Double = 0
    private var sweepElapsed: Double = 0

    // 各色噪声生成器状态
    private var pinkB0: Double = 0
    private var pinkB1: Double = 0
    private var pinkB2: Double = 0
    private var brownState: Double = 0
    private var bluePrevWhite: Double = 0
    private var violetPrev1: Double = 0
    private var violetPrev2: Double = 0
    private var greyLowState: Double = 0
    private var greyPrevWhite: Double = 0
    private var fxPrevNoise: Double = 0 // 沙锤/镲片高通噪声状态

    // 试音模拟编排表（通用音阶/节奏型，非原曲）
    private static let trapStarts: [Double] = [0, 2.0, 3.5, 5.0, 6.5]
    private static let trapFreqs: [Double] = [43.65, 43.65, 51.91, 38.89, 49.0] // F1 F1 Ab1 Eb1 G1
    private static let trapDurations: [Double] = [1.9, 1.4, 1.4, 1.4, 1.45]
    private static let vocalNotes: [Double] = [220, 261.63, 293.66, 329.63, 293.66, 261.63, 220, 196] // A3 C4 D4 E4 D4 C4 A3 G3


    /// 切换噪声颜色时清状态，避免残留状态爆音
    private func resetNoiseState() {
        pinkB0 = 0; pinkB1 = 0; pinkB2 = 0
        brownState = 0
        bluePrevWhite = 0
        violetPrev1 = 0; violetPrev2 = 0
        greyLowState = 0; greyPrevWhite = 0
    }

    /// 生成一个噪声样本（已归一化到相近响度并限幅，峰值约 ≤0.95）
    private func nextNoiseSample(color: NoiseColor? = nil) -> Double {
        let white = Double.random(in: -1.0...1.0)
        let raw: Double
        switch color ?? audioNoiseColor {
        case .white:
            raw = white * 0.7
        case .pink:
            // Paul Kellet 滤波算法
            pinkB0 = 0.99765 * pinkB0 + white * 0.0990460
            pinkB1 = 0.96300 * pinkB1 + white * 0.2965164
            pinkB2 = 0.57000 * pinkB2 + white * 1.0526913
            raw = (pinkB0 + pinkB1 + pinkB2 + white * 0.1848) * 0.18
        case .brown:
            // 白噪声积分（累积）+ 泄漏系数防漂移，低频能量最重
            brownState = 0.995 * brownState + white * 0.02
            raw = brownState * 3.0
        case .blue:
            // 一阶差分（高通），能量随频率上升
            raw = (white - bluePrevWhite) * 0.45
            bluePrevWhite = white
        case .violet:
            // 二阶差分，高频更极端
            raw = (white - 2 * violetPrev1 + violetPrev2) * 0.25
            violetPrev2 = violetPrev1
            violetPrev1 = white
        case .grey:
            // 近似等响曲线加权：白噪声 + 低频补偿 + 高频补偿的滤波器组近似
            greyLowState = 0.995 * greyLowState + white * 0.02
            let high = white - greyPrevWhite
            greyPrevWhite = white
            raw = white * 0.35 + greyLowState * 1.6 + high * 0.22
        }
        // 软限幅防爆音
        return tanh(raw) * 0.95
    }

    private let sampleRate: Double = 44100
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?

    // MARK: - 实时波形/频谱可视化缓冲
    // 音频线程把最终输出样本（已含音量/声道增益）批量写入环形缓冲，
    // 界面 15fps 取快照。裸指针避免 Swift 数组并发读写 COW 问题；
    // 锁只在每个渲染回调末尾和取快照时短暂持有，不逐样本加锁。
    private let vizCapacity = 32768 // 约 0.74 秒，够 20Hz 频谱分析
    private let vizLeft: UnsafeMutablePointer<Float>
    private let vizRight: UnsafeMutablePointer<Float>
    private let vizStagingCapacity = 8192
    private let vizStagingLeft: UnsafeMutablePointer<Float>
    private let vizStagingRight: UnsafeMutablePointer<Float>
    private var vizWriteIndex = 0
    private var vizFilled = 0
    private let vizLock = NSLock()
    // 以下仅主线程取快照时使用（显示增益平滑 / 频谱衰减保持 / Hann 窗缓存）
    private var vizGain: Double = 1
    private var vizSpectrumSmooth = [Float](repeating: 0, count: 32)
    private var vizWindow: [Double] = []
    private var vizFFTSize = 0
    private var vizFFTRev: [Int] = []
    private var vizFFTTwiddleReal: [Double] = []
    private var vizFFTTwiddleImag: [Double] = []
    /// 32 个频谱频段中心频率：20Hz–16kHz 对数分布，低频段间隔小、细化
    static let spectrumFrequencies: [Double] =
        (0..<32).map { 20.0 * pow(800.0, Double($0) / 31.0) }

    init() {
        vizLeft = UnsafeMutablePointer<Float>.allocate(capacity: vizCapacity)
        vizRight = UnsafeMutablePointer<Float>.allocate(capacity: vizCapacity)
        vizLeft.initialize(repeating: 0, count: vizCapacity)
        vizRight.initialize(repeating: 0, count: vizCapacity)
        vizStagingLeft = UnsafeMutablePointer<Float>.allocate(capacity: vizStagingCapacity)
        vizStagingRight = UnsafeMutablePointer<Float>.allocate(capacity: vizStagingCapacity)
        vizStagingLeft.initialize(repeating: 0, count: vizStagingCapacity)
        vizStagingRight.initialize(repeating: 0, count: vizStagingCapacity)
        setupEngine()
    }

    deinit {
        vizLeft.deinitialize(count: vizCapacity)
        vizRight.deinitialize(count: vizCapacity)
        vizStagingLeft.deinitialize(count: vizStagingCapacity)
        vizStagingRight.deinitialize(count: vizStagingCapacity)
        vizLeft.deallocate()
        vizRight.deallocate()
        vizStagingLeft.deallocate()
        vizStagingRight.deallocate()
    }

    // MARK: - 引擎搭建

    private func setupEngine() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            return
        }

        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self = self else {
                // 引擎已释放，输出静音
                let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for buffer in ablPointer {
                    if let data = buffer.mData {
                        memset(data, 0, Int(buffer.mDataByteSize))
                    }
                }
                return noErr
            }
            self.render(frameCount: frameCount, audioBufferList: audioBufferList)
            return noErr
        }

        sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }

    // MARK: - 播放控制

    /// 选择音响测试子项目（重置相位/包络/扫频进度）
    func selectSpeakerTest(name: String, detail: String, signal: SpeakerTestSignal,
                           frequency: Double = 50,
                           sweepStart: Double = 20, sweepEnd: Double = 200) {
        speakerTestName = name
        speakerTestDetail = detail
        audioTestSignal = signal
        audioTestFrequency = frequency
        audioTestSweepStart = sweepStart
        audioTestSweepEnd = sweepEnd
        phase = 0
        testElapsed = 0
        sweepElapsed = 0
    }

    /// 当前音响测试频率（波形动画用）
    var speakerTestFrequency: Double { audioTestFrequency }

    func toggle() {
        if isPlaying {
            stop()
        } else {
            start()
        }
    }

    func start() {
        clearVisualization()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            if !engine.isRunning {
                try engine.start()
            }
            isPlaying = true
        } catch {
            isPlaying = false
            print("音频引擎启动失败: \(error)")
        }
    }

    func stop() {
        engine.stop()
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 试音模拟合成工具（音频线程）

    /// 等功率声像：pan -1 最左、0 居中、+1 最右
    private func panGains(_ pan: Double) -> (left: Double, right: Double) {
        let angle = (min(max(pan, -1), 1) + 1) * Double.pi / 4
        return (cos(angle), sin(angle))
    }

    /// 拨弦音色（低音提琴/吉他）：谐波列 + 高次谐波衰减更快，local 为距起音秒数
    private func pluckedTone(freq: Double, local: Double, decay: Double) -> Double {
        guard local >= 0 else { return 0 }
        let attack = min(local / 0.004, 1.0)
        var sum = 0.0
        let amps: [Double] = [1.0, 0.55, 0.32, 0.20, 0.12, 0.07]
        for (i, amp) in amps.enumerated() {
            let n = Double(i + 1)
            sum += amp * exp(-local * decay * (1.0 + 0.5 * Double(i)))
                * sin(2 * Double.pi * n * freq * local)
        }
        return sum / 2.1 * attack
    }

    /// 钢琴式音色：谐波带轻微不谐和性，衰减比拨弦慢
    private func pianoTone(freq: Double, local: Double) -> Double {
        guard local >= 0 else { return 0 }
        let attack = min(local / 0.003, 1.0)
        var sum = 0.0
        for n in 1...6 {
            let hn = Double(n)
            let partial = hn * freq * sqrt(1 + 0.0002 * hn * hn)
            sum += exp(-local * (1.6 + 0.7 * Double(n - 1))) / hn
                * sin(2 * Double.pi * partial * local)
        }
        return sum / 1.8 * attack
    }

    /// 弦乐长音：锯齿波谐波列 + 慢起慢落 + 颤音（相位调制）
    private func stringTone(freq: Double, local: Double, duration: Double) -> Double {
        guard local >= 0, local < duration else { return 0 }
        let attack = min(local / 0.8, 1.0)
        let release = min(max((duration - local) / 0.8, 0.0), 1.0)
        let vibIndex = min(max((local - 0.6) / 1.0, 0.0), 1.0) * 0.25
        let basePhase = 2 * Double.pi * freq * local
            + vibIndex * sin(2 * Double.pi * 5.2 * local)
        var sum = 0.0
        for n in 1...8 {
            sum += sin(Double(n) * basePhase) / Double(n)
        }
        return sum / 2.4 * attack * release
    }

    /// 高通噪声短击（沙锤/踩镲/齿音）：一阶差分去低频 + 指数衰减
    private func hissBurst(local: Double, decay: Double) -> Double {
        guard local >= 0 else { return 0 }
        let white = Double.random(in: -1.0...1.0)
        let high = white - fxPrevNoise
        fxPrevNoise = white
        return high * 0.6 * exp(-local * decay)
    }

    /// 底鼓一击：音高下滑 + 衰减包络
    private func kickHit(local: Double, baseFreq: Double) -> Double {
        guard local >= 0 else { return 0 }
        // 相位为瞬时频率（基频+110Hz 指数下滑）的积分
        let phase = 2 * Double.pi * (baseFreq * local + 110.0 / 28.0 * (1 - exp(-local * 28)))
        return sin(phase) * exp(-local * 9)
    }


    // MARK: - 可视化快照（主线程调用，15fps）

    private func clearVisualization() {
        vizLock.lock()
        vizWriteIndex = 0
        vizFilled = 0
        vizLock.unlock()
        vizGain = 1
        vizSpectrumSmooth = [Float](repeating: 0, count: 32)
    }

    /// 音频线程：把本回调暂存的样本批量写入环形缓冲
    private func appendVisualization(count: Int) {
        guard count > 0 else { return }
        vizLock.lock()
        var remaining = count
        var offset = 0
        while remaining > 0 {
            let chunk = min(remaining, vizCapacity - vizWriteIndex)
            vizLeft.advanced(by: vizWriteIndex)
                .update(from: vizStagingLeft.advanced(by: offset), count: chunk)
            vizRight.advanced(by: vizWriteIndex)
                .update(from: vizStagingRight.advanced(by: offset), count: chunk)
            vizWriteIndex = (vizWriteIndex + chunk) % vizCapacity
            offset += chunk
            remaining -= chunk
        }
        vizFilled = min(vizFilled + count, vizCapacity)
        vizLock.unlock()
    }

    /// 取一帧快照：波形取最近约 93ms（4096 样本）做 min/max 包络并过零触发对齐，
    /// 频谱对最近 16384 样本（约 371ms，20Hz 约 7 个周期）做 FFT，
    /// 按 32 个对数频段取峰值。16384 点 FFT 在 15fps 下开销很小。
    func visualizationSnapshot(columns: Int = 160) -> AudioVisualizationSnapshot {
        let wanted = 16384
        vizLock.lock()
        let count = min(vizFilled, wanted)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        if count > 0 {
            let start = (vizWriteIndex - count + vizCapacity) % vizCapacity
            for i in 0..<count {
                let idx = (start + i) % vizCapacity
                left[i] = vizLeft[idx]
                right[i] = vizRight[idx]
            }
        }
        vizLock.unlock()
        guard count >= 1024 else { return .empty }

        // 波形窗口 + 过零触发（找最近的上升过零点对齐，波形不乱跳）
        let windowSize = min(4096, count)
        let latestStart = count - windowSize
        var waveStart = latestStart
        let earliest = max(1, latestStart - 2048)
        if latestStart >= earliest {
            var i = latestStart
            while i >= earliest {
                let prev = (Double(left[i - 1]) + Double(right[i - 1])) / 2
                let cur = (Double(left[i]) + Double(right[i])) / 2
                if prev < 0 && cur >= 0 { waveStart = i; break }
                i -= 1
            }
        }

        // 峰值与显示增益（平滑自动增益：小音量也看得清，峰值 dB 仍报实际值）
        var peak: Double = 0
        for i in waveStart..<(waveStart + windowSize) {
            peak = max(peak, Double(abs(left[i])), Double(abs(right[i])))
        }
        let targetGain = peak > 0.001 ? min(0.88 / peak, 16.0) : 1.0
        vizGain += (targetGain - vizGain) * 0.35
        let gain = Float(vizGain)

        // min/max 包络降采样到 columns 列
        var leftMin = [Float](repeating: 0, count: columns)
        var leftMax = [Float](repeating: 0, count: columns)
        var rightMin = [Float](repeating: 0, count: columns)
        var rightMax = [Float](repeating: 0, count: columns)
        for col in 0..<columns {
            let segStart = waveStart + windowSize * col / columns
            let segEnd = max(segStart + 1, waveStart + windowSize * (col + 1) / columns)
            var lMin: Float = .greatestFiniteMagnitude
            var lMax: Float = -.greatestFiniteMagnitude
            var rMin: Float = .greatestFiniteMagnitude
            var rMax: Float = -.greatestFiniteMagnitude
            for i in segStart..<min(segEnd, waveStart + windowSize) {
                lMin = min(lMin, left[i]); lMax = max(lMax, left[i])
                rMin = min(rMin, right[i]); rMax = max(rMax, right[i])
            }
            leftMin[col] = lMin * gain; leftMax[col] = lMax * gain
            rightMin[col] = rMin * gain; rightMax[col] = rMax * gain
        }

        // 频谱：单声道混合 + Hann 窗 + FFT，32 个对数频段取峰值幅度。
        // （单点 Goertzel 在高频段会落在 Hann 主瓣零点上漏检纯音，必须整段 FFT 取峰值。）
        var fftSize = 1024
        while fftSize * 2 <= count { fftSize *= 2 }
        if vizFFTSize != fftSize {
            vizFFTSize = fftSize
            vizWindow = (0..<fftSize).map {
                0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(fftSize - 1))
            }
            let bits = Int(log2(Double(fftSize)))
            vizFFTRev = (0..<fftSize).map { i in
                var reversed = 0
                var value = i
                for _ in 0..<bits {
                    reversed = (reversed << 1) | (value & 1)
                    value >>= 1
                }
                return reversed
            }
            vizFFTTwiddleReal = (0..<(fftSize / 2)).map {
                cos(2 * Double.pi * Double($0) / Double(fftSize))
            }
            vizFFTTwiddleImag = (0..<(fftSize / 2)).map {
                -sin(2 * Double.pi * Double($0) / Double(fftSize))
            }
        }
        var re = [Double](repeating: 0, count: fftSize)
        var im = [Double](repeating: 0, count: fftSize)
        let fftStart = count - fftSize
        for i in 0..<fftSize {
            re[vizFFTRev[i]] = (Double(left[fftStart + i]) + Double(right[fftStart + i]))
                / 2 * vizWindow[i]
        }
        var length = 2
        while length <= fftSize {
            let half = length / 2
            let step = fftSize / length
            var start = 0
            while start < fftSize {
                for k in 0..<half {
                    let twiddle = k * step
                    let wr = vizFFTTwiddleReal[twiddle]
                    let wi = vizFFTTwiddleImag[twiddle]
                    let even = start + k
                    let odd = start + k + half
                    let vr = re[odd] * wr - im[odd] * wi
                    let vi = re[odd] * wi + im[odd] * wr
                    re[odd] = re[even] - vr
                    im[odd] = im[even] - vi
                    re[even] += vr
                    im[even] += vi
                }
                start += length
            }
            length *= 2
        }
        var bandAmplitude = [Double](repeating: 0, count: 32)
        let bandRatio = pow(800.0, 1.0 / 31.0)
        for bin in 1..<(fftSize / 2) {
            let freq = Double(bin) * sampleRate / Double(fftSize)
            if freq < 16 || freq > 18000 { continue }
            let band = min(max(Int((log(freq / 20.0) / log(bandRatio)).rounded()), 0), 31)
            let amplitude = 4 * hypot(re[bin], im[bin]) / Double(fftSize)
            if amplitude > bandAmplitude[band] { bandAmplitude[band] = amplitude }
        }
        var spectrum = [Float](repeating: 0, count: 32)
        for band in 0..<32 {
            let levelDB = 20 * log10(max(bandAmplitude[band] * vizGain, 1e-6))
            let normalized = Float(min(max((levelDB + 55) / 55, 0), 1))
            // 快攻慢放，柱子不闪烁
            vizSpectrumSmooth[band] = max(normalized, vizSpectrumSmooth[band] * 0.84)
            spectrum[band] = vizSpectrumSmooth[band]
        }

        return AudioVisualizationSnapshot(
            leftMin: leftMin, leftMax: leftMax,
            rightMin: rightMin, rightMax: rightMax,
            spectrum: spectrum,
            peakDB: 20 * log10(max(peak, 1e-6)))
    }

    // MARK: - 实时渲染（音频线程）

    private func render(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let frames = Int(frameCount)
        let twoPi = 2.0 * Double.pi
        var stagingCount = 0

        for frame in 0..<frames {
            // 1. 生成样本（双耳节拍左右不同，其余模式左右相同）
            var leftSample: Double = 0
            var rightSample: Double = 0
            var sample: Double = 0
            switch audioSoundMode {
            case .binaural, .monroe:
                // 双耳节拍左右耳自由频率；门罗脑波左耳=载波、右耳=载波+差频
                let leftFreq = audioSoundMode == .monroe ? audioMonroeCarrierFrequency : audioLeftFrequency
                let rightFreq = audioSoundMode == .monroe ? audioMonroeCarrierFrequency + audioMonroeBeatFrequency : audioRightFrequency
                leftSample = sin(phaseLeft)
                phaseLeft += twoPi * leftFreq / sampleRate
                if phaseLeft > twoPi { phaseLeft -= twoPi }
                rightSample = sin(phaseRight)
                phaseRight += twoPi * rightFreq / sampleRate
                if phaseRight > twoPi { phaseRight -= twoPi }
                sample = 0
            case .tone:
                sample = sin(phase)
                phase += twoPi * audioFrequency / sampleRate
                if phase > twoPi { phase -= twoPi }

            case .sweep:
                let duration = max(audioSweepDuration, 1)
                let progress = min(sweepElapsed / duration, 1.0)
                // 对数扫频：低频段停留更久，听感均匀
                let start = max(audioSweepStart, 1)
                let end = max(audioSweepEnd, 1)
                let currentFrequency = exp(log(start) + (log(end) - log(start)) * progress)
                sample = sin(phase)
                phase += twoPi * currentFrequency / sampleRate
                if phase > twoPi { phase -= twoPi }
                sweepElapsed += 1.0 / sampleRate
                if sweepElapsed >= duration {
                    sweepElapsed = 0 // 循环扫频
                }

            case .noise:
                sample = nextNoiseSample()

            case .antiPhase:
                // 反相抵消：同频正弦波 + 可调相位偏移，手动对齐到与驻波反相的位置
                // 相位平滑逼近目标值，拖动滑杆时不爆音/不咔哒
                var diff = audioAntiPhaseTarget - audioAntiPhaseCurrent
                while diff > Double.pi { diff -= twoPi }
                while diff < -Double.pi { diff += twoPi }
                audioAntiPhaseCurrent += diff * 0.002
                sample = sin(phase + audioAntiPhaseCurrent) * audioAntiVolume
                phase += twoPi * audioAntiFrequency / sampleRate
                if phase > twoPi { phase -= twoPi }

            case .speakerTest:
                sample = 0
                switch audioTestSignal {
                case .tone:
                    sample = sin(phase)
                    phase += twoPi * audioTestFrequency / sampleRate
                    if phase > twoPi { phase -= twoPi }
                case .harmonic:
                    // 基频 + 谐波合成，模拟乐器低音的泛音
                    sample = (sin(phase) + 0.5 * sin(2 * phase)
                              + 0.25 * sin(3 * phase) + 0.12 * sin(4 * phase)) / 1.6
                    phase += twoPi * audioTestFrequency / sampleRate
                    if phase > twoPi { phase -= twoPi }
                case .kick:
                    // 底鼓：每秒一击，音高从高滑到基频，振幅指数衰减
                    let t = testElapsed.truncatingRemainder(dividingBy: 1.0)
                    if t < 1.0 / sampleRate { phase = 0 }
                    let instFreq = audioTestFrequency + 110 * exp(-t * 28)
                    let env = exp(-t * 9)
                    sample = sin(phase) * env
                    phase += twoPi * instFreq / sampleRate
                    if phase > twoPi { phase -= twoPi }
                case .eight08:
                    // 808：每 2 秒一击，长音缓慢衰减，带少量二次谐波
                    let t = testElapsed.truncatingRemainder(dividingBy: 2.0)
                    if t < 1.0 / sampleRate { phase = 0 }
                    let env = min(t / 0.005, 1.0) * (0.25 + 0.75 * exp(-t * 1.4))
                    sample = (sin(phase) + 0.18 * sin(2 * phase)) / 1.1 * env
                    phase += twoPi * audioTestFrequency / sampleRate
                    if phase > twoPi { phase -= twoPi }
                case .pinkNoise:
                    sample = nextNoiseSample(color: .pink)
                case .channelID:
                    // 2 秒一轮：前半左声道 880Hz 滴声，后半右声道 1320Hz
                    let t = testElapsed.truncatingRemainder(dividingBy: 2.0)
                    let beepOn = (t.truncatingRemainder(dividingBy: 0.5)) < 0.32
                    if beepOn {
                        let freq = t < 1.0 ? 880.0 : 1320.0
                        let v = sin(phase)
                        phase += twoPi * freq / sampleRate
                        if phase > twoPi { phase -= twoPi }
                        if t < 1.0 { leftSample = v } else { rightSample = v }
                    }
                case .phaseTone:
                    let v = sin(phase)
                    phase += twoPi * audioTestFrequency / sampleRate
                    if phase > twoPi { phase -= twoPi }
                    leftSample = v
                    rightSample = audioPhaseInverted ? -v : v
                case .sweep:
                    let duration = max(audioTestSweepDuration, 1)
                    let progress = min(sweepElapsed / duration, 1.0)
                    let start = max(audioTestSweepStart, 1)
                    let end = max(audioTestSweepEnd, 1)
                    let currentFrequency = exp(log(start) + (log(end) - log(start)) * progress)
                    sample = sin(phase)
                    phase += twoPi * currentFrequency / sampleRate
                    if phase > twoPi { phase -= twoPi }
                    sweepElapsed += 1.0 / sampleRate
                    if sweepElapsed >= duration { sweepElapsed = 0 }
                case .deepBassSim:
                    // 通用深低音效果模拟（非原曲）：先安静 3 秒，
                    // 再深沉正弦低音以节奏脉冲进入，音高阶梯变化，循环。
                    // 听下潜深度、音高是否清晰、收尾是否拖泥带水（控制力）。
                    let notes: [Double] = [36.7, 41.2, 43.7, 49.0, 43.7, 41.2, 36.7, 32.7]
                    let stepDur = 1.5
                    let cycle = 3.0 + stepDur * Double(notes.count)
                    let t = testElapsed.truncatingRemainder(dividingBy: cycle)
                    if t >= 3.0 {
                        let idx = min(Int((t - 3.0) / stepDur), notes.count - 1)
                        let local = (t - 3.0).truncatingRemainder(dividingBy: stepDur)
                        let freq = notes[idx]
                        // 脉冲包络：快起、缓落，尾部留小间隙听收尾
                        let attack = min(local / 0.06, 1.0)
                        let release = local > stepDur - 0.25
                            ? max((stepDur - local) / 0.25, 0.0) : 1.0
                        let env = attack * release * (0.55 + 0.45 * exp(-local * 1.2))
                        sample = (sin(phase) + 0.35 * sin(2 * phase)
                                  + 0.12 * sin(3 * phase)) / 1.5 * env
                        phase += twoPi * freq / sampleRate
                        if phase > twoPi { phase -= twoPi }
                    }
                case .doubleBassPluck:
                    // 通用低音提琴拨弦模拟（非原曲）：基频+谐波+拨弦衰减包络，
                    // 低音琶音慢速演奏，听低频质感和琴弦弹性。
                    let notes: [Double] = [41.2, 55.0, 61.7, 82.4, 61.7, 55.0, 49.0, 41.2] // E1 A1 B1 E2 B1 A1 G1 E1
                    let stepDur = 1.8
                    let cycle = stepDur * Double(notes.count)
                    let t = testElapsed.truncatingRemainder(dividingBy: cycle)
                    let idx = min(Int(t / stepDur), notes.count - 1)
                    let local = t.truncatingRemainder(dividingBy: stepDur)
                    let freq = notes[idx]
                    // 拨弦：起音极快，整体指数衰减；高次谐波衰减更快（音色由亮变闷）
                    let attack = min(local / 0.004, 1.0)
                    var sum = 0.0
                    let amps: [Double] = [1.0, 0.55, 0.32, 0.20, 0.12, 0.07]
                    for (i, amp) in amps.enumerated() {
                        let n = Double(i + 1)
                        sum += amp * exp(-local * (1.1 + 0.55 * Double(i))) * sin(n * phase)
                    }
                    // 拨弦瞬间的琴弦摩擦声（极短粉红噪声）
                    let scratch = local < 0.03 ? nextNoiseSample(color: .pink) * 0.10 * (1 - local / 0.03) : 0
                    sample = (sum / 2.1 + scratch) * attack
                    phase += twoPi * freq / sampleRate
                    if phase > twoPi { phase -= twoPi }
                case .bassVoice:
                    // 男低音人声模拟：谐波列 + 共振峰加权（约 350Hz / 900Hz）+ 轻微颤音，
                    // 几个低音长音轮换，听人声低频厚度和下潜。
                    let notes: [Double] = [65.4, 73.4, 82.4, 73.4] // C2 D2 E2 D2
                    let stepDur = 3.0
                    let cycle = stepDur * Double(notes.count)
                    let t = testElapsed.truncatingRemainder(dividingBy: cycle)
                    let idx = min(Int(t / stepDur), notes.count - 1)
                    let local = t.truncatingRemainder(dividingBy: stepDur)
                    let baseFreq = notes[idx]
                    // 颤音：起音 0.5 秒后逐渐加入，5Hz、深度约 ±0.6%
                    let vibDepth = min(max((local - 0.5) / 0.8, 0.0), 1.0) * 0.006
                    let freq = baseFreq * (1.0 + vibDepth * sin(twoPi * 5.0 * testElapsed))
                    let attack = min(local / 0.18, 1.0)
                    let release = local > stepDur - 0.35
                        ? max((stepDur - local) / 0.35, 0.0) : 1.0
                    var sum = 0.0
                    for n in 1...14 {
                        let hn = Double(n)
                        let hf = hn * baseFreq
                        // 共振峰：350Hz 与 900Hz 附近谐波增强，模拟口腔共鸣
                        let formant = exp(-pow((hf - 350) / 260, 2))
                            + 0.55 * exp(-pow((hf - 900) / 380, 2))
                        sum += (0.25 + formant) / hn * sin(hn * phase)
                    }
                    // 少量气息噪声
                    let breath = nextNoiseSample(color: .pink) * 0.025
                    sample = tanh((sum / 1.15 + breath) * attack * release) * 0.95
                    phase += twoPi * freq / sampleRate
                    if phase > twoPi { phase -= twoPi }
                case .stereoEnsemble:
                    // 立体声乐器片段模拟（通用编排，非原曲）：约 20 秒循环，4 小节和声进行，
                    // 低音提琴拨弦偏左、钢琴高音偏右、吉他居中偏右、沙锤左右交替、弦乐长音铺底。
                    // 听各乐器位置是否清晰分开、声场宽度和各频段层次。
                    let barDur = 5.0
                    let t = testElapsed.truncatingRemainder(dividingBy: barDur * 4)
                    let bar = min(Int(t / barDur), 3)
                    let barLocal = t - Double(bar) * barDur
                    let root: Double
                    let tones: [Double]
                    switch bar {
                    case 0: root = 55.0; tones = [220, 261.63, 329.63]      // Am
                    case 1: root = 43.65; tones = [174.61, 220, 261.63]     // F
                    case 2: root = 65.41; tones = [196, 261.63, 329.63]     // C
                    default: root = 49.0; tones = [196, 246.94, 293.66]     // G
                    }
                    var mixL = 0.0
                    var mixR = 0.0
                    // 弦乐长音铺底：三声部左右展开，左右轻微失谐增宽
                    for (i, f) in tones.enumerated() {
                        let g = panGains([-0.4, 0.0, 0.4][i])
                        mixL += stringTone(freq: f * 0.9985, local: barLocal, duration: barDur) * 0.16 * g.left
                        mixR += stringTone(freq: f * 1.0015, local: barLocal, duration: barDur) * 0.16 * g.right
                    }
                    // 低音提琴拨弦偏左：根音-五音-八度-五音
                    let beatDur = 1.25
                    let beat = min(Int(barLocal / beatDur), 3)
                    let beatLocal = barLocal - Double(beat) * beatDur
                    let bassFreq = [root, root * 1.5, root * 2, root * 1.5][beat]
                    var g = panGains(-0.65)
                    let bass = pluckedTone(freq: bassFreq, local: beatLocal, decay: 1.1) * 0.55
                    mixL += bass * g.left
                    mixR += bass * g.right
                    // 轻底鼓居中垫底（第 1、3 拍）
                    if beat % 2 == 0 {
                        let kick = kickHit(local: beatLocal, baseFreq: 52) * 0.32
                        mixL += kick * 0.707
                        mixR += kick * 0.707
                    }
                    // 钢琴高音偏右：错拍琶音
                    let pianoTime = barLocal - 0.625
                    if pianoTime >= 0 {
                        let idx = min(Int(pianoTime / 0.625), 6)
                        let local = pianoTime - Double(idx) * 0.625
                        let f = tones[[2, 1, 0, 1, 2, 1, 0][idx]] * 2
                        g = panGains(0.65)
                        let v = pianoTone(freq: f, local: local) * 0.34
                        mixL += v * g.left
                        mixR += v * g.right
                    }
                    // 吉他拨弦居中偏右
                    let guitarTime = barLocal - 0.3125
                    if guitarTime >= 0 {
                        let idx = min(Int(guitarTime / beatDur), 3)
                        let local = guitarTime - Double(idx) * beatDur
                        let f = tones[[0, 1, 2, 1][idx]]
                        g = panGains(0.3)
                        let v = pluckedTone(freq: f, local: local, decay: 2.2) * 0.30
                        mixL += v * g.left
                        mixR += v * g.right
                    }
                    // 沙锤左右交替
                    let shakerIdx = min(Int(barLocal / 0.625), 7)
                    let shakerLocal = barLocal - Double(shakerIdx) * 0.625
                    let shaker = hissBurst(local: shakerLocal, decay: 38)
                        * (shakerIdx % 2 == 0 ? 0.20 : 0.13)
                    g = panGains(shakerIdx % 2 == 0 ? -0.8 : 0.8)
                    mixL += shaker * g.left
                    mixR += shaker * g.right
                    leftSample = tanh(mixL) * 0.95
                    rightSample = tanh(mixR) * 0.95
                case .liveDrums:
                    // 现场鼓组模拟（通用节奏型，非原曲）：约 100BPM，底鼓+军鼓+踩镲+吊镲，
                    // 4 小节循环。听打击力度、速度感（收放是否拖泥带水）和镲片高频质感。
                    let stepDur = 0.15
                    let t = testElapsed.truncatingRemainder(dividingBy: stepDur * 64)
                    var mixL = 0.0
                    var mixR = 0.0
                    // 底鼓居中：每小节第 1、3 拍，偶数小节加一脚切分
                    let kickLocal = t.truncatingRemainder(dividingBy: stepDur * 8)
                    var kick = kickHit(local: kickLocal, baseFreq: 55) * 0.75
                    let extraLocal = t.truncatingRemainder(dividingBy: stepDur * 32) - stepDur * 26
                    if extraLocal >= 0 && extraLocal < 0.6 {
                        kick += kickHit(local: extraLocal, baseFreq: 55) * 0.6
                    }
                    mixL += kick * 0.707
                    mixR += kick * 0.707
                    // 军鼓略偏左：每小节第 2、4 拍，噪声+鼓腔共鸣
                    var snareLocal = (t - stepDur * 4).truncatingRemainder(dividingBy: stepDur * 8)
                    if snareLocal < 0 { snareLocal += stepDur * 8 }
                    let snare = hissBurst(local: snareLocal, decay: 26) * 0.55
                        + sin(twoPi * 190 * snareLocal) * exp(-snareLocal * 22) * 0.32
                    var g = panGains(-0.1)
                    mixL += snare * g.left
                    mixR += snare * g.right
                    // 踩镲偏右：八分音符，强弱交替，每小节末开镲
                    let hatIdx = min(Int(t / (stepDur * 2)), 31)
                    let hatLocal = t - Double(hatIdx) * stepDur * 2
                    let openHat = hatIdx % 8 == 7
                    let hat = hissBurst(local: hatLocal, decay: openHat ? 10 : 55)
                        * (hatIdx % 2 == 0 ? 0.22 : 0.14)
                    g = panGains(0.35)
                    mixL += hat * g.left
                    mixR += hat * g.right
                    // 吊镲：每轮开头一击，长衰减
                    if t < 3.0 {
                        let crash = hissBurst(local: t, decay: 2.2) * 0.22
                        g = panGains(0.2)
                        mixL += crash * g.left
                        mixR += crash * g.right
                    }
                    leftSample = tanh(mixL) * 0.95
                    rightSample = tanh(mixR) * 0.95
                case .trap808:
                    // 808 电子低音节奏模拟（通用节奏型，非原曲）：8 秒循环，
                    // 808 长低音居中（单声道低频）+ 电子底鼓/拍手+快速踩镲。听超低频量感和控制力。
                    let t = testElapsed.truncatingRemainder(dividingBy: 8.0)
                    var mixL = 0.0
                    var mixR = 0.0
                    for i in 0..<Self.trapStarts.count {
                        let local = t - Self.trapStarts[i]
                        let duration = Self.trapDurations[i]
                        guard local >= 0, local < duration else { continue }
                        let freq = Self.trapFreqs[i]
                        let attack = min(local / 0.005, 1.0)
                        let release = min(max((duration - local) / 0.15, 0.0), 1.0)
                        let env = attack * release * (0.3 + 0.7 * exp(-local * 1.1))
                        // 起音音高下滑的相位积分
                        let ph = twoPi * (freq * local + 1.5 * (1 - exp(-local * 20)))
                        let bass = (sin(ph) + 0.15 * sin(2 * ph)) / 1.1 * env * 0.85
                        let click = kickHit(local: local, baseFreq: 58) * 0.28
                        mixL += (bass + click) * 0.707
                        mixR += (bass + click) * 0.707
                    }
                    // 电子拍手/军鼓：第 2、6 秒
                    var clapLocal = (t - 2.0).truncatingRemainder(dividingBy: 4.0)
                    if clapLocal < 0 { clapLocal += 4.0 }
                    let clap = hissBurst(local: clapLocal, decay: 18) * 0.38
                        + sin(twoPi * 210 * clapLocal) * exp(-clapLocal * 20) * 0.18
                    mixL += clap * 0.707
                    mixR += clap * 0.707
                    // 踩镲：四分之一拍，末尾半秒加速滚奏，左右交替
                    let hatStep = t >= 7.5 ? 0.0625 : 0.25
                    let hatIdx = Int(t / hatStep)
                    let hatLocal = t - Double(hatIdx) * hatStep
                    let hat = hissBurst(local: hatLocal, decay: 60) * 0.16
                    let g = panGains(hatIdx % 2 == 0 ? -0.45 : 0.45)
                    mixL += hat * g.left
                    mixR += hat * g.right
                    leftSample = tanh(mixL) * 0.95
                    rightSample = tanh(mixR) * 0.95
                case .vocalSolo:
                    // 人声清唱模拟（通用音阶，非原曲）：中频人声共振峰旋律长音，
                    // 元音轮换、带颤音和句首齿音。听人声清晰度、齿音是否刺耳、口型变化。
                    let noteDur = 2.0
                    let t = testElapsed.truncatingRemainder(dividingBy: noteDur * Double(Self.vocalNotes.count))
                    let idx = min(Int(t / noteDur), Self.vocalNotes.count - 1)
                    let local = t - Double(idx) * noteDur
                    let baseFreq = Self.vocalNotes[idx]
                    let formant1: Double
                    let formant2: Double
                    switch idx % 4 { // 元音 a / e / i / o 近似共振峰
                    case 0: formant1 = 730; formant2 = 1090
                    case 1: formant1 = 530; formant2 = 1840
                    case 2: formant1 = 270; formant2 = 2290
                    default: formant1 = 570; formant2 = 840
                    }
                    let vibIndex = min(max((local - 0.4) / 0.8, 0.0), 1.0) * 0.35
                    let basePhase = twoPi * baseFreq * local
                        + vibIndex * sin(twoPi * 5.5 * local)
                    var sum = 0.0
                    for n in 1...24 {
                        let hn = Double(n)
                        let hf = hn * baseFreq
                        let formant = exp(-pow((hf - formant1) / 220, 2))
                            + 0.6 * exp(-pow((hf - formant2) / 320, 2))
                        sum += (0.18 + formant) / hn * sin(hn * basePhase)
                    }
                    let attack = min(local / 0.15, 1.0)
                    let release = min(max((noteDur - local) / 0.3, 0.0), 1.0)
                    let breath = nextNoiseSample(color: .pink) * 0.02
                    var voice = tanh((sum / 1.3 + breath) * attack * release) * 0.9
                    // 句首齿音（偶数音起音处短促嘶声），测齿音控制
                    if idx % 2 == 0 && local < 0.18 {
                        voice += hissBurst(local: local, decay: 14) * 0.16
                    }
                    leftSample = voice * 0.75
                    rightSample = voice * 0.75
                case .stringEnsemble:
                    // 弦乐群模拟（通用和声进行，非原曲）：16 秒循环，4 个长音和弦，
                    // 大提琴低声部+中提琴/小提琴多声部左右展开、轻微失谐合奏。听中高频细腻度和声场宽度。
                    let barDur = 4.0
                    let t = testElapsed.truncatingRemainder(dividingBy: barDur * 4)
                    let bar = min(Int(t / barDur), 3)
                    let barLocal = t - Double(bar) * barDur
                    let tones: [Double]
                    switch bar {
                    case 0: tones = [110, 220, 261.63, 329.63]       // Am
                    case 1: tones = [87.31, 174.61, 220, 261.63]     // F
                    case 2: tones = [130.81, 196, 261.63, 329.63]    // C
                    default: tones = [98, 196, 246.94, 293.66]       // G
                    }
                    var mixL = 0.0
                    var mixR = 0.0
                    for (i, f) in tones.enumerated() {
                        let g = panGains([-0.5, -0.2, 0.2, 0.5][i])
                        let amp = i == 0 ? 0.22 : 0.17
                        // 每声部左右各一把轻微失谐，模拟多人合奏的厚度
                        mixL += stringTone(freq: f * 0.998, local: barLocal, duration: barDur) * amp * g.left
                        mixR += stringTone(freq: f * 1.002, local: barLocal, duration: barDur) * amp * g.right
                    }
                    // 第一小提琴高音旋律线偏右
                    let melody = tones[3] * 2
                    let g = panGains(0.25)
                    mixL += stringTone(freq: melody * 0.999, local: barLocal, duration: barDur) * 0.11 * g.left
                    mixR += stringTone(freq: melody * 1.001, local: barLocal, duration: barDur) * 0.11 * g.right
                    leftSample = tanh(mixL) * 0.95
                    rightSample = tanh(mixR) * 0.95
                }
                testElapsed += 1.0 / sampleRate
            }

            let ownStereo = audioSoundMode == .binaural || audioSoundMode == .monroe
                || (audioSoundMode == .speakerTest
                    && (audioTestSignal == .channelID || audioTestSignal == .phaseTone
                        || audioTestSignal == .stereoEnsemble || audioTestSignal == .liveDrums
                        || audioTestSignal == .trap808 || audioTestSignal == .vocalSolo
                        || audioTestSignal == .stringEnsemble))
            if !ownStereo {
                leftSample = sample
                rightSample = sample
            }

            // 2. 声道增益（双耳节拍/门罗脑波强制双声道，不受声道模式影响）
            var leftGain: Double = 1
            var rightGain: Double = 1
            switch (audioSoundMode == .binaural || audioSoundMode == .monroe || audioSoundMode == .speakerTest) ? .both : audioChannelMode {
            case .both:
                break
            case .left:
                rightGain = 0
            case .right:
                leftGain = 0
            case .alternate:
                // 每秒切换一次左右
                if Int(sampleTime) % 2 == 0 {
                    rightGain = 0
                } else {
                    leftGain = 0
                }
            }

            // 3. 写入左右声道，并暂存一份给波形/频谱可视化
            let leftOut = Float(leftSample * audioVolume * 0.9 * leftGain)
            let rightOut = Float(rightSample * audioVolume * 0.9 * rightGain)
            for (channelIndex, buffer) in ablPointer.enumerated() {
                guard let data = buffer.mData else { continue }
                let pointer = data.assumingMemoryBound(to: Float.self)
                pointer[frame] = channelIndex == 0 ? leftOut : rightOut
            }
            vizStagingLeft[stagingCount] = leftOut
            vizStagingRight[stagingCount] = rightOut
            stagingCount += 1
            if stagingCount >= vizStagingCapacity {
                appendVisualization(count: stagingCount)
                stagingCount = 0
            }

            sampleTime += 1.0 / sampleRate
        }
        appendVisualization(count: stagingCount)
    }
}
