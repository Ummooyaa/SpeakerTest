import AVFoundation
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
    case pinkNoise = "粉红噪声"
    case whiteNoise = "白噪声"

    var id: String { rawValue }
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

    @Published var sweepStartFrequency: Double = 20 {
        didSet { audioSweepStart = sweepStartFrequency }
    }

    @Published var sweepEndFrequency: Double = 200 {
        didSet { audioSweepEnd = sweepEndFrequency }
    }

    @Published var sweepDuration: Double = 30 {
        didSet { audioSweepDuration = sweepDuration }
    }

    // MARK: - 音频线程状态

    private var audioFrequency: Double = 49
    private var audioVolume: Double = 0.2
    private var audioChannelMode: ChannelMode = .both
    private var audioSoundMode: SoundMode = .tone
    private var audioSweepStart: Double = 20
    private var audioSweepEnd: Double = 200
    private var audioSweepDuration: Double = 30

    private var phase: Double = 0
    private var sampleTime: Double = 0
    private var sweepElapsed: Double = 0

    // 粉红噪声滤波器状态（Paul Kellet 算法）
    private var pinkB0: Double = 0
    private var pinkB1: Double = 0
    private var pinkB2: Double = 0

    private let sampleRate: Double = 44100
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?

    init() {
        setupEngine()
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

    func toggle() {
        if isPlaying {
            stop()
        } else {
            start()
        }
    }

    func start() {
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

    // MARK: - 实时渲染（音频线程）

    private func render(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let frames = Int(frameCount)
        let twoPi = 2.0 * Double.pi

        for frame in 0..<frames {
            // 1. 生成单声道样本
            let sample: Double
            switch audioSoundMode {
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

            case .whiteNoise:
                sample = Double.random(in: -1.0...1.0) * 0.7

            case .pinkNoise:
                let white = Double.random(in: -1.0...1.0)
                pinkB0 = 0.99765 * pinkB0 + white * 0.0990460
                pinkB1 = 0.96300 * pinkB1 + white * 0.2965164
                pinkB2 = 0.57000 * pinkB2 + white * 1.0526913
                let pink = pinkB0 + pinkB1 + pinkB2 + white * 0.1848
                sample = max(-1.0, min(1.0, pink * 0.18))
            }

            // 2. 声道增益
            var leftGain: Double = 1
            var rightGain: Double = 1
            switch audioChannelMode {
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

            // 3. 写入左右声道
            let amplitude = sample * audioVolume * 0.9
            for (channelIndex, buffer) in ablPointer.enumerated() {
                guard let data = buffer.mData else { continue }
                let pointer = data.assumingMemoryBound(to: Float.self)
                let gain = channelIndex == 0 ? leftGain : rightGain
                pointer[frame] = Float(amplitude * gain)
            }

            sampleTime += 1.0 / sampleRate
        }
    }
}
