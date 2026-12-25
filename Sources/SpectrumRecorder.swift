import SwiftUI
import AVFoundation
import Accelerate

// MARK: - 频谱录制（复刻 ToneScope 思路：实时频谱 + 录制 + 频谱解码回放）
// ToneScope 本体闭源，这里是自研实现：麦克风 FFT 实时频谱，录制存 WAV + 频谱帧 JSON，
// 回放分两种：原声回放；频谱合成回放（按录下的每帧峰值频率用正弦叠加重新合成低音）。

struct SpectrumPeak: Codable { var freq: Double; var amp: Double }
struct SpectrumFrame: Codable { var t: Double; var peaks: [SpectrumPeak] }

final class SpectrumRecorder: ObservableObject {
    @Published var bars: [Double] = Array(repeating: 0, count: 64) // 10–1000Hz 对数
    @Published var peakFreq: Double = 0
    @Published var isMonitoring = false
    @Published var isRecording = false
    @Published var recordSeconds: Double = 0
    @Published var lastWav: URL?
    @Published var lastJSON: URL?
    @Published var status = "点开始监听看实时频谱"

    private let engine = AVAudioEngine()
    private var fftSetup: FFTSetup?
    private let fftSize = 16384
    private var ring: [Float] = []
    private var writeFile: AVAudioFile?
    private var frames: [SpectrumFrame] = []
    private var recordStart: Date?
    private var lastFrameTime: Double = 0
    private var player: AVAudioPlayer?

    func toggleMonitor() { isMonitoring ? stopAll() : start() }

    private func start() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else { self.status = "没给麦克风权限，去设置里打开"; return }
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .measurement,
                                            options: [.defaultToSpeaker])
                    try session.setActive(true)
                    let input = self.engine.inputNode
                    let format = input.outputFormat(forBus: 0)
                    self.fftSetup = vDSP_create_fftsetup(vDSP_Length(log2(Double(self.fftSize))), FFTRadix(kFFTRadix2))
                    input.removeTap(onBus: 0)
                    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                        self?.process(buffer: buffer, sampleRate: format.sampleRate)
                    }
                    self.engine.prepare()
                    try self.engine.start()
                    self.isMonitoring = true
                    self.status = "监听中，低频峰值看下方数字"
                } catch { self.status = "启动失败：\(error.localizedDescription)" }
            }
        }
    }

    private func stopAll() {
        if isRecording { stopRecording() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isMonitoring = false
        status = "已停止监听"
    }

    private func process(buffer: AVAudioPCMBuffer, sampleRate: Double) {
        if isRecording, let file = writeFile { try? file.write(from: buffer) }
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        ring.append(contentsOf: UnsafeBufferPointer(start: ch, count: n))
        if ring.count > fftSize { ring.removeFirst(ring.count - fftSize) }
        guard ring.count == fftSize, let setup = fftSetup else { return }

        var windowed = [Float](repeating: 0, count: fftSize)
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        vDSP_vmul(ring, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
        var real = [Float](repeating: 0, count: fftSize / 2)
        var imag = [Float](repeating: 0, count: fftSize / 2)
        var mags = [Float](repeating: 0, count: fftSize / 2)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(fftSize / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2(Double(fftSize))), FFTDirection(kFFTDirection_Forward))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))
            }
        }
        let binHz = sampleRate / Double(fftSize)
        // 64 条对数柱 10–1000Hz，dB 归一化
        var newBars: [Double] = []
        for i in 0..<64 {
            let f0 = 10.0 * pow(100.0, Double(i) / 64.0)
            let f1 = 10.0 * pow(100.0, Double(i + 1) / 64.0)
            let b0 = max(1, Int(f0 / binHz)), b1 = min(fftSize / 2 - 1, max(b0 + 1, Int(f1 / binHz)))
            let m = mags[b0...b1].max() ?? 0
            let db = 10 * log10(Double(m) + 1e-12)
            newBars.append(min(1, max(0, (db + 40) / 80)))
        }
        // 峰值（15–500Hz）
        var bestBin = 1; var bestMag: Float = 0
        for b in max(1, Int(15 / binHz))...min(fftSize / 2 - 1, Int(500 / binHz)) where mags[b] > bestMag {
            bestMag = mags[b]; bestBin = b
        }
        let pf = Double(bestBin) * binHz
        // 录制时每 0.25 秒存一帧峰值（15–500Hz 前 8 个局部峰）
        if isRecording, let start = recordStart {
            let t = Date().timeIntervalSince(start)
            if t - lastFrameTime >= 0.25 {
                lastFrameTime = t
                var peaks: [SpectrumPeak] = []
                let lo = max(2, Int(15 / binHz)), hi = min(fftSize / 2 - 2, Int(500 / binHz))
                for b in lo...hi where mags[b] > mags[b - 1] && mags[b] >= mags[b + 1] {
                    peaks.append(SpectrumPeak(freq: Double(b) * binHz, amp: Double(mags[b])))
                }
                peaks.sort { $0.amp > $1.amp }
                peaks = Array(peaks.prefix(8))
                if let mx = peaks.first?.amp, mx > 0 {
                    peaks = peaks.map { SpectrumPeak(freq: $0.freq, amp: $0.amp / mx) }
                }
                frames.append(SpectrumFrame(t: t, peaks: peaks))
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.bars = newBars
            self.peakFreq = pf
            if self.isRecording, let s = self.recordStart {
                self.recordSeconds = Date().timeIntervalSince(s)
            }
        }
    }

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    private func docs() -> URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private func startRecording() {
        if !isMonitoring { start() }
        let fmt = engine.inputNode.outputFormat(forBus: 0)
        let name = "频谱录制-\(Int(Date().timeIntervalSince1970)).wav"
        let url = docs().appendingPathComponent(name)
        do {
            writeFile = try AVAudioFile(forWriting: url, settings: fmt.settings)
            lastWav = url
            frames = []; lastFrameTime = -1; recordStart = Date(); recordSeconds = 0
            isRecording = true
            status = "录制中…"
        } catch { status = "录制启动失败：\(error.localizedDescription)" }
    }

    private func stopRecording() {
        isRecording = false
        writeFile = nil
        let url = docs().appendingPathComponent("频谱数据-\(Int(Date().timeIntervalSince1970)).json")
        if let data = try? JSONEncoder().encode(frames) {
            try? data.write(to: url); lastJSON = url
        }
        status = "录好了 \(String(format: "%.1f", recordSeconds)) 秒，\(frames.count) 帧频谱"
    }

    func playOriginal() {
        guard let url = lastWav else { return }
        player = try? AVAudioPlayer(contentsOf: url); player?.play()
        status = "回放原声中"
    }

    /// 频谱解码合成回放：按每帧峰值频率正弦叠加，重新合成出低音
    func playSynth() {
        guard !frames.isEmpty else { status = "先录一段再合成回放"; return }
        status = "合成中…"
        let framesCopy = frames
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sr = 44100.0
            let frameDur = 0.25
            let total = min(60.0, Double(framesCopy.count) * frameDur)
            let count = Int(total * sr)
            var samples = [Float](repeating: 0, count: count)
            for (fi, frame) in framesCopy.enumerated() {
                let start = Int(Double(fi) * frameDur * sr)
                let len = Int(frameDur * sr)
                for peak in frame.peaks where peak.freq >= 15 && peak.freq <= 500 {
                    let amp = Float(peak.amp) * 0.25
                    for i in 0..<len where start + i < count {
                        let t = Double(start + i) / sr
                        let env = Float(sin(Double.pi * Double(i) / Double(len))) // 帧间淡入淡出防咔哒
                        samples[start + i] += amp * env * Float(sin(2 * Double.pi * peak.freq * t))
                    }
                }
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("频谱合成回放.wav")
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let ch = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count { ch[i] = max(-0.95, min(0.95, samples[i])) }
            if let file = try? AVAudioFile(forWriting: url, settings: format.settings) {
                try? file.write(from: buffer)
            }
            DispatchQueue.main.async {
                self?.player = try? AVAudioPlayer(contentsOf: url)
                self?.player?.play()
                self?.status = "频谱合成回放中（正弦叠加还原低音）"
            }
        }
    }
}

struct SpectrumRecorderView: View {
    @StateObject private var rec = SpectrumRecorder()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("频谱录制 Spectrum", systemImage: "waveform.badge.magnifyingglass").font(.title2.bold())
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(rec.bars.enumerated()), id: \.offset) { _, v in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(v > 0.75 ? Color.red : (v > 0.5 ? Color.orange : Color.green))
                        .frame(height: CGFloat(max(2, v * 260)))
                        .frame(maxWidth: .infinity)
                }
            }.frame(height: 260)
            Text("10Hz ——— 1000Hz（对数）  峰值 \(String(format: "%.1f", rec.peakFreq)) Hz")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button(rec.isMonitoring ? "停止监听" : "开始监听") { rec.toggleMonitor() }
                    .buttonStyle(.borderedProminent).tint(rec.isMonitoring ? .red : .blue)
                Button(rec.isRecording ? "停止录制 \(String(format: "%.0f", rec.recordSeconds))s" : "开始录制") {
                    rec.toggleRecording()
                }.buttonStyle(.borderedProminent).tint(rec.isRecording ? .red : .orange)
            }
            HStack(spacing: 10) {
                Button("回放原声") { rec.playOriginal() }.buttonStyle(.bordered)
                    .disabled(rec.lastWav == nil)
                Button("频谱合成回放") { rec.playSynth() }.buttonStyle(.bordered)
                    .disabled(rec.lastJSON == nil)
                if let wav = rec.lastWav { ShareLink(item: wav) { Text("导出") } }
            }
            Text(rec.status).font(.footnote).foregroundStyle(.secondary)
        }.card(cornerRadius: 24)
    }
}
