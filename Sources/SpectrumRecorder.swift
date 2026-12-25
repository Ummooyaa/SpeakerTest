import SwiftUI
import AVFoundation
import Accelerate

// MARK: - 频谱录制（精细模仿 ToneScope 画面，自研实现）
// 上半：黄色实时频谱曲线 + 网格 + dB 刻度 + 峰值蓝点标注 + 红色峰值保持线
// 下半：紫色瀑布图（频谱图，约 20 秒历史）
// 频率 1–1300Hz 对数轴，幅度 -150 ~ -20 dB，峰值标注 5 个。
// 录制存 WAV + 频谱帧 JSON；回放切 .playback 会话走蓝牙 A2DP，不再只出扬声器。

struct SpectrumPeak: Codable { var freq: Double; var amp: Double }
struct SpectrumFrame: Codable { var t: Double; var peaks: [SpectrumPeak] }
struct DisplayPeak: Identifiable { let id = UUID(); var freq: Double; var db: Double }

final class SpectrumRecorder: ObservableObject {
    static let freqMin = 1.0
    static let freqMax = 1300.0
    static let dbMin = -150.0
    static let dbMax = -20.0
    static let pointCount = 300

    @Published var curve: [Double] = Array(repeating: dbMin, count: pointCount)     // 实时曲线 dB
    @Published var peakHold: [Double] = Array(repeating: dbMin, count: pointCount)  // 峰值保持 dB
    @Published var displayPeaks: [DisplayPeak] = []                                  // 5 个峰值标注
    @Published var waterfall: CGImage?                                               // 瀑布图
    @Published var peakFreq: Double = 0
    @Published var isMonitoring = false
    @Published var isRecording = false
    @Published var recordSeconds: Double = 0
    @Published var lastWav: URL?
    @Published var lastJSON: URL?
    @Published var status = "点开始监听看实时频谱"

    private var engine = AVAudioEngine()
    private var tapFormat: AVAudioFormat?
    private var pendingRecording = false
    private var fftSetup: FFTSetup?
    private let fftSize = 16384
    private var ring: [Float] = []
    private var writeFile: AVAudioFile?
    private var frames: [SpectrumFrame] = []
    private var recordStart: Date?
    private var lastFrameTime: Double = 0
    private var player: AVAudioPlayer?
    private var prevCurve: [Double] = Array(repeating: dbMin, count: pointCount)
    private var holdCurve: [Double] = Array(repeating: dbMin, count: pointCount)
    private var waterfallRows: [[Float]] = []   // 每行 120 列，0~1，新行在最上
    private var lastWaterfallTime: Double = 0

    func toggleMonitor() { isMonitoring ? stopAll() : start() }

    private func start() {
        if AVAudioApplication.shared.recordPermission == .denied {
            status = "没给麦克风权限：设置→LiveContainer→麦克风打开（容器里权限算宿主的）"
            pendingRecording = false
            return
        }
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else {
                    self.status = "没给麦克风权限：设置→LiveContainer→麦克风打开（容器里权限算宿主的）"
                    self.pendingRecording = false
                    return
                }
                self.attemptStart()
            }
        }
    }

    /// 会话配置逐级降级重试。1.6.0 的 .playAndRecord+.measurement+.allowBluetoothA2DP
    /// 在 LiveContainer 里 engine.start 抛 'what'(2003329396)；1.5.3 的
    /// .measurement+.defaultToSpeaker 是实测能启动的，放第一位。
    /// 监听时没有声音输出，输出走扬声器不影响录制；回放仍切 .playback 走蓝牙。
    private func attemptStart() {
        let configs: [(AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)] = [
            (.playAndRecord, .measurement, [.defaultToSpeaker]),
            (.playAndRecord, .default, [.defaultToSpeaker]),
            (.playAndRecord, .measurement, []),
            (.record, .measurement, []),
        ]
        var lastError: Error?
        var diag = ""
        for (i, cfg) in configs.enumerated() {
            do {
                if i > 0 { engine = AVAudioEngine() }  // 失败后引擎状态不可信，重建
                let session = AVAudioSession.sharedInstance()
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                try session.setCategory(cfg.0, mode: cfg.1, options: cfg.2)
                try? session.setPreferredSampleRate(48000)
                try session.setActive(true)
                // 输入优先内置麦，避免蓝牙耳机 HFP 把采样率拉到 8/16k
                if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                    try? session.setPreferredInput(builtIn)
                }
                let input = engine.inputNode
                let outFmt = input.outputFormat(forBus: 0)
                let inFmt = input.inputFormat(forBus: 0)
                diag = "out \(Int(outFmt.sampleRate))Hz/\(outFmt.channelCount)ch in \(Int(inFmt.sampleRate))Hz/\(inFmt.channelCount)ch"
                guard outFmt.sampleRate > 0, outFmt.channelCount > 0 else {
                    throw NSError(domain: "SpectrumRecorder", code: -1,
                                  userInfo: [NSLocalizedDescriptionKey: "输入格式无效（\(diag)），麦克风可能被宿主占用"])
                }
                if fftSetup == nil {
                    fftSetup = vDSP_create_fftsetup(vDSP_Length(log2(Double(fftSize))), FFTRadix(kFFTRadix2))
                }
                input.removeTap(onBus: 0)
                // format 传 nil 让系统选，采样率以实际 buffer 为准，避开格式不匹配的 'what'
                input.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
                    self?.process(buffer: buffer, sampleRate: buffer.format.sampleRate)
                }
                engine.prepare()
                try engine.start()
                isMonitoring = true
                status = "监听中，1–1300Hz（\(diag)）"
                if pendingRecording {
                    pendingRecording = false
                    beginRecording(format: tapFormat ?? outFmt)
                }
                return
            } catch {
                lastError = error
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        }
        pendingRecording = false
        status = "启动失败：\(lastError?.localizedDescription ?? "未知")（\(diag)）"
    }

    private func stopAll() {
        if isRecording { stopRecording() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isMonitoring = false
        status = "已停止监听"
    }

    private func process(buffer: AVAudioPCMBuffer, sampleRate: Double) {
        guard sampleRate > 0 else { return }
        if tapFormat == nil { tapFormat = buffer.format }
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
        // 300 个对数频点 1–1300Hz，dB 显示值（偏移校准到 -150~-20 刻度）
        var newCurve: [Double] = []
        newCurve.reserveCapacity(Self.pointCount)
        for i in 0..<Self.pointCount {
            let f = Self.freqMin * pow(Self.freqMax / Self.freqMin, Double(i) / Double(Self.pointCount - 1))
            let b = min(fftSize / 2 - 2, max(1, Int(f / binHz)))
            let m = max(mags[b - 1], mags[b], mags[b + 1])
            let db = 10 * log10(Double(m) + 1e-12) - 95
            newCurve.append(min(Self.dbMax, max(Self.dbMin, db)))
        }
        // 时间平滑：上升快、下降慢，曲线不乱跳
        for i in 0..<Self.pointCount {
            newCurve[i] = max(newCurve[i], prevCurve[i] - 2.5)
        }
        prevCurve = newCurve
        // 峰值保持：约 10 秒衰减
        for i in 0..<Self.pointCount {
            holdCurve[i] = max(newCurve[i], holdCurve[i] - 0.12)
        }
        // 5 个峰值标注（局部极大，按强度取，频率间隔至少 1.12 倍）
        var candidates: [DisplayPeak] = []
        for i in 2..<(Self.pointCount - 2) {
            let v = newCurve[i]
            if v >= newCurve[i - 1], v >= newCurve[i + 1], v >= newCurve[i - 2], v >= newCurve[i + 2], v > -120 {
                let f = Self.freqMin * pow(Self.freqMax / Self.freqMin, Double(i) / Double(Self.pointCount - 1))
                if f >= 5 { candidates.append(DisplayPeak(freq: f, db: v)) }
            }
        }
        candidates.sort { $0.db > $1.db }
        var peaks: [DisplayPeak] = []
        for c in candidates where peaks.count < 5 {
            if peaks.allSatisfy({ max($0.freq, c.freq) / min($0.freq, c.freq) > 1.12 }) {
                peaks.append(c)
            }
        }
        peaks.sort { $0.freq < $1.freq }
        let pf = peaks.max(by: { $0.db < $1.db })?.freq ?? 0

        // 瀑布图：每 0.2 秒一行，100 行 ≈ 20 秒
        let now = Date().timeIntervalSince1970
        var newWaterfall: CGImage?
        if now - lastWaterfallTime >= 0.2 {
            lastWaterfallTime = now
            var row: [Float] = []
            row.reserveCapacity(120)
            for c in 0..<120 {
                let idx = c * (Self.pointCount - 1) / 119
                row.append(Float(min(1, max(0, (newCurve[idx] - Self.dbMin) / (Self.dbMax - Self.dbMin)))))
            }
            waterfallRows.insert(row, at: 0)
            if waterfallRows.count > 100 { waterfallRows.removeLast(waterfallRows.count - 100) }
            newWaterfall = Self.makeWaterfallImage(rows: waterfallRows)
        }

        // 录制时每 0.25 秒存一帧峰值（15–500Hz 前 8 个局部峰，供合成回放）
        if isRecording, let start = recordStart {
            let t = Date().timeIntervalSince(start)
            if t - lastFrameTime >= 0.25 {
                lastFrameTime = t
                var framePeaks: [SpectrumPeak] = []
                let lo = max(2, Int(15 / binHz)), hi = min(fftSize / 2 - 2, Int(500 / binHz))
                for b in lo...hi where mags[b] > mags[b - 1] && mags[b] >= mags[b + 1] {
                    framePeaks.append(SpectrumPeak(freq: Double(b) * binHz, amp: Double(mags[b])))
                }
                framePeaks.sort { $0.amp > $1.amp }
                framePeaks = Array(framePeaks.prefix(8))
                if let mx = framePeaks.first?.amp, mx > 0 {
                    framePeaks = framePeaks.map { SpectrumPeak(freq: $0.freq, amp: $0.amp / mx) }
                }
                frames.append(SpectrumFrame(t: t, peaks: framePeaks))
            }
        }
        let holdCopy = holdCurve
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.curve = newCurve
            self.peakHold = holdCopy
            self.displayPeaks = peaks
            self.peakFreq = pf
            if let img = newWaterfall { self.waterfall = img }
            if self.isRecording, let s = self.recordStart {
                self.recordSeconds = Date().timeIntervalSince(s)
            }
        }
    }

    /// 紫色瀑布图配色（magma 风：黑→紫→品红→橙→黄）
    private static func makeWaterfallImage(rows: [[Float]]) -> CGImage? {
        guard !rows.isEmpty else { return nil }
        let w = 120, h = 100
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let v: Float = y < rows.count ? rows[y][x] : 0
                let (r, g, b) = magma(v)
                let o = (y * w + x) * 4
                pixels[o] = r; pixels[o + 1] = g; pixels[o + 2] = b; pixels[o + 3] = 255
            }
        }
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        return ctx.makeImage()
    }

    private static func magma(_ v: Float) -> (UInt8, UInt8, UInt8) {
        let stops: [(Float, Float, Float, Float)] = [
            (0.0, 0, 0, 4), (0.25, 80, 18, 123), (0.5, 183, 55, 121),
            (0.75, 251, 136, 97), (1.0, 252, 253, 191)
        ]
        for i in 1..<stops.count where v <= stops[i].0 {
            let (x0, r0, g0, b0) = stops[i - 1]
            let (x1, r1, g1, b1) = stops[i]
            let t = (v - x0) / max(0.0001, x1 - x0)
            return (UInt8(r0 + (r1 - r0) * t), UInt8(g0 + (g1 - g0) * t), UInt8(b0 + (b1 - b0) * t))
        }
        return (252, 253, 191)
    }

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    private func docs() -> URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private func startRecording() {
        // 没监听先启动监听，成功后由 attemptStart 回调 beginRecording，
        // 不能在引擎没起来时拿 outputFormat 建文件（可能是 0Hz 无效格式）
        guard isMonitoring else { pendingRecording = true; start(); return }
        beginRecording(format: tapFormat ?? engine.inputNode.outputFormat(forBus: 0))
    }

    private func beginRecording(format fmt: AVAudioFormat) {
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
            status = "录制启动失败：输入格式无效 \(Int(fmt.sampleRate))Hz/\(fmt.channelCount)ch"
            return
        }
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

    /// 回放前停监听并切 .playback：走蓝牙 A2DP，不再被 .defaultToSpeaker 锁扬声器
    private func play(url: URL, label: String) {
        if isMonitoring { stopAll() }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.allowBluetoothA2DP])
            try session.overrideOutputAudioPort(.none)
            try session.setActive(true)
        } catch { status = "音频会话切换失败：\(error.localizedDescription)"; return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        status = label
    }

    func playOriginal() {
        guard let url = lastWav else { return }
        play(url: url, label: "回放原声中（蓝牙优先）")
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
                        let env = Float(sin(Double.pi * Double(i) / Double(len)))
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
                self?.play(url: url, label: "频谱合成回放中（正弦叠加还原低音，蓝牙优先）")
            }
        }
    }
}

// MARK: - 频谱页（ToneScope 风：黑底黄线 + 网格刻度 + 蓝点峰值 + 紫瀑布）

struct SpectrumRecorderView: View {
    @StateObject private var rec = SpectrumRecorder()
    private let gutter: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("频谱录制 Spectrum", systemImage: "waveform.badge.magnifyingglass").font(.title2.bold())
            VStack(spacing: 0) {
                spectrumCanvas.frame(height: 320)
                waterfallView.frame(height: 190)
            }
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Text("1–1300Hz（对数）  -150~-20dB  最强峰值 \(String(format: "%.1f", rec.peakFreq)) Hz")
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

    private func xFor(freq: Double, plot: CGRect) -> CGFloat {
        let t = log10(max(1, freq) / SpectrumRecorder.freqMin) / log10(SpectrumRecorder.freqMax / SpectrumRecorder.freqMin)
        return plot.minX + CGFloat(t) * plot.width
    }
    private func yFor(db: Double, plot: CGRect) -> CGFloat {
        let t = (SpectrumRecorder.dbMax - db) / (SpectrumRecorder.dbMax - SpectrumRecorder.dbMin)
        return plot.minY + CGFloat(t) * plot.height
    }

    private var spectrumCanvas: some View {
        Canvas { context, size in
            let plot = CGRect(x: gutter, y: 8, width: size.width - gutter - 6, height: size.height - 28)
            // 网格：横线每 10dB，纵线对数刻度
            var grid = Path()
            for db in stride(from: -140.0, through: -30.0, by: 10.0) {
                let y = yFor(db: db, plot: plot)
                grid.move(to: CGPoint(x: plot.minX, y: y))
                grid.addLine(to: CGPoint(x: plot.maxX, y: y))
            }
            for decade in [1.0, 10.0, 100.0] {
                for m in 2...9 {
                    let f = decade * Double(m)
                    if f > SpectrumRecorder.freqMax { break }
                    let x = xFor(freq: f, plot: plot)
                    grid.move(to: CGPoint(x: x, y: plot.minY))
                    grid.addLine(to: CGPoint(x: x, y: plot.maxY))
                }
            }
            context.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 0.5)
            var major = Path()
            for f in [1.0, 10.0, 100.0, 1000.0] {
                let x = xFor(freq: f, plot: plot)
                major.move(to: CGPoint(x: x, y: plot.minY))
                major.addLine(to: CGPoint(x: x, y: plot.maxY))
            }
            context.stroke(major, with: .color(.white.opacity(0.3)), lineWidth: 0.7)
            // dB 刻度文字
            for db in stride(from: -140.0, through: -20.0, by: 20.0) {
                let y = yFor(db: db, plot: plot)
                context.draw(Text("\(Int(db)) dB").font(.system(size: 9)).foregroundColor(.gray),
                             at: CGPoint(x: gutter - 4, y: y), anchor: .trailing)
            }
            // 频率刻度文字
            for (f, label) in [(10.0, "10"), (100.0, "100"), (1000.0, "1k")] {
                context.draw(Text(label).font(.system(size: 9)).foregroundColor(.gray),
                             at: CGPoint(x: xFor(freq: f, plot: plot), y: plot.maxY + 10))
            }
            // 峰值保持线（暗红）
            context.stroke(curvePath(rec.peakHold, plot: plot),
                           with: .color(Color(red: 0.55, green: 0.1, blue: 0.15)), lineWidth: 1)
            // 实时曲线（黄）
            context.stroke(curvePath(rec.curve, plot: plot),
                           with: .color(Color(red: 1, green: 0.85, blue: 0.1)), lineWidth: 1.3)
            // 峰值蓝点 + 频率标注
            for peak in rec.displayPeaks {
                let p = CGPoint(x: xFor(freq: peak.freq, plot: plot), y: yFor(db: peak.db, plot: plot))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)),
                             with: .color(Color(red: 0.35, green: 0.8, blue: 1)))
                context.draw(Text(String(format: "%.1f", peak.freq))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Color(red: 0.35, green: 0.8, blue: 1)),
                             at: CGPoint(x: p.x, y: p.y - 14))
            }
        }
    }

    private func curvePath(_ values: [Double], plot: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        for (i, db) in values.enumerated() {
            let f = SpectrumRecorder.freqMin * pow(SpectrumRecorder.freqMax / SpectrumRecorder.freqMin,
                                                   Double(i) / Double(values.count - 1))
            let p = CGPoint(x: xFor(freq: f, plot: plot), y: yFor(db: db, plot: plot))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    private var waterfallView: some View {
        HStack(spacing: 0) {
            VStack {
                Text("0s"); Spacer(); Text("-10s"); Spacer(); Text("-20s")
            }
            .font(.system(size: 9)).foregroundStyle(.gray)
            .frame(width: gutter)
            .padding(.vertical, 4)
            Group {
                if let img = rec.waterfall {
                    Image(decorative: img, scale: 1).resizable().interpolation(.none)
                } else {
                    Color.black
                }
            }
            .padding(.trailing, 6)
        }
    }
}
