import SwiftUI

// MARK: - 普通圆角卡片（系统分组背景，轻量无毛玻璃）

struct CardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}

extension View {
    func card(cornerRadius: CGFloat = 16) -> some View {
        modifier(CardModifier(cornerRadius: cornerRadius))
    }
}


// MARK: - 动态波形（播放时动，停止静止）

/// 顶部卡片的动态波形：播放时 15fps TimelineView + Canvas，未播放时静态绘制一次不重绘。
/// 纯音/扫频流动正弦、双耳/门罗左右双波、噪声均衡器柱；停止时静止低振幅。
struct WaveformView: View, Equatable {
    let isPlaying: Bool
    let mode: SoundMode
    /// 纯音频率（扫频时传起止频率的几何平均）
    let frequency: Double
    let leftFrequency: Double
    let rightFrequency: Double
    let beatFrequency: Double
    let noiseColor: NoiseColor
    let volume: Double

    var body: some View {
        Group {
            if isPlaying {
                TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
                    waveformCanvas(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                // 未播放：静态绘制一次，不启动 TimelineView，避免滚动时持续重绘
                waveformCanvas(time: 0)
            }
        }
        .frame(height: 56)
        .accessibilityHidden(true)
    }

    private func waveformCanvas(time: Double) -> some View {
            Canvas { context, size in
                let ampScale = isPlaying ? (0.45 + 0.55 * volume) : 0.3
                switch mode {
                case .tone, .sweep, .speakerTest:
                    let path = sinePath(size: size,
                                        cycles: cycles(for: frequency),
                                        phase: time * 2.4,
                                        ampScale: ampScale)
                    context.stroke(path,
                                   with: .color(.cyan.opacity(isPlaying ? 0.95 : 0.55)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                case .binaural, .monroe:
                    // 左右双波：右波相位速度随差频错开，差频越大错位越快
                    let beatSpeed = min(max(beatFrequency, 0), 40) * 0.35
                    let leftPath = sinePath(size: size,
                                            cycles: cycles(for: leftFrequency),
                                            phase: time * 2.0,
                                            ampScale: ampScale * 0.75)
                    let rightPath = sinePath(size: size,
                                             cycles: cycles(for: rightFrequency),
                                             phase: time * (2.0 + beatSpeed),
                                             ampScale: ampScale * 0.75)
                    context.stroke(leftPath,
                                   with: .color(.cyan.opacity(isPlaying ? 0.9 : 0.5)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    context.stroke(rightPath,
                                   with: .color(.pink.opacity(isPlaying ? 0.9 : 0.5)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                case .noise:
                    drawNoiseBars(context: context, size: size, time: time, ampScale: ampScale)
                }
            }
    }

    /// 频率越高，波形周期数越多（对数映射 20Hz→1.5 个周期，20kHz→9 个周期）
    private func cycles(for freq: Double) -> Double {
        let clamped = min(max(freq, 20), 20000)
        let t = (log10(clamped) - log10(20.0)) / (log10(20000.0) - log10(20.0))
        return 1.5 + t * 7.5
    }

    private func sinePath(size: CGSize, cycles: Double, phase: Double, ampScale: Double) -> Path {
        var path = Path()
        let steps = 60
        let midY = size.height / 2
        let amp = size.height * 0.42 * CGFloat(ampScale)
        for i in 0...steps {
            let ratio = Double(i) / Double(steps)
            let x = size.width * CGFloat(ratio)
            let y = midY + amp * CGFloat(sin(ratio * cycles * 2 * Double.pi - phase))
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }

    private var noiseBarColor: Color {
        switch noiseColor {
        case .white: return .gray
        case .pink: return .pink
        case .brown: return .brown
        case .blue: return .blue
        case .violet: return .purple
        case .grey: return .gray.opacity(0.75)
        }
    }

    private func drawNoiseBars(context: GraphicsContext, size: CGSize, time: Double, ampScale: Double) {
        let barCount = 20
        let spacing: CGFloat = 3
        let barWidth = (size.width - spacing * CGFloat(barCount - 1)) / CGFloat(barCount)
        for i in 0..<barCount {
            let ratio = Double(i) / Double(barCount - 1) // 0=低频端 1=高频端
            // 按噪声颜色做频谱倾斜：棕/粉红低频高，蓝/紫高频高，白/灰平坦
            let tilt: Double
            switch noiseColor {
            case .brown: tilt = 1.15 - ratio * 0.75
            case .pink: tilt = 1.05 - ratio * 0.45
            case .blue: tilt = 0.55 + ratio * 0.6
            case .violet: tilt = 0.4 + ratio * 0.85
            case .white, .grey: tilt = 0.9
            }
            let wave = isPlaying
                ? 0.58 + 0.27 * sin(time * 7.0 + Double(i) * 1.7)
                       + 0.15 * sin(time * 11.3 + Double(i) * 0.63)
                : 0.45 + 0.18 * sin(Double(i) * 1.7)
            let level = min(max(wave * tilt * ampScale, 0.08), 1.0)
            let barHeight = size.height * CGFloat(level)
            let x = CGFloat(i) * (barWidth + spacing)
            let rect = CGRect(x: x,
                              y: (size.height - barHeight) / 2,
                              width: barWidth,
                              height: barHeight)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                         with: .color(noiseBarColor.opacity(isPlaying ? 0.9 : 0.5)))
        }
    }
}

struct ContentView: View {
    @StateObject private var audio = AudioEngineManager()
    @State private var frequencyText: String = "49"
    @State private var leftText: String = "200"
    @State private var rightText: String = "210"
    @FocusState private var focusedField: Field?

    private enum Field { case frequency, left, right }

    /// 脑波区间（门罗区间图，差频范围）
    private struct BrainwaveBand: Identifiable, Equatable {
        let id: String
        let name: String
        let chineseName: String
        let desc: String
        let range: ClosedRange<Double>
        let icon: String
        /// 中英并列显示名，如「Beta 贝塔」
        var displayName: String { "\(name) \(chineseName)" }
        var rangeText: String {
            "\(formatBandValue(range.lowerBound))–\(formatBandValue(range.upperBound)) Hz"
        }
        private func formatBandValue(_ v: Double) -> String {
            v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.1f", v)
        }
    }
    private let brainwaveBands: [BrainwaveBand] = [
        BrainwaveBand(id: "delta", name: "Delta", chineseName: "德尔塔", desc: "深层睡眠", range: 0.5...3, icon: "moon.zzz.fill"),
        BrainwaveBand(id: "theta", name: "Theta", chineseName: "西塔", desc: "深层冥想/做梦", range: 4...7, icon: "brain.head.profile"),
        BrainwaveBand(id: "alpha", name: "Alpha", chineseName: "阿尔法", desc: "视觉化/冥想", range: 8...13, icon: "leaf.fill"),
        BrainwaveBand(id: "beta", name: "Beta", chineseName: "贝塔", desc: "清醒", range: 14...40, icon: "target"),
        BrainwaveBand(id: "gamma", name: "Gamma", chineseName: "伽玛", desc: "注意力非常集中", range: 40...100, icon: "bolt.fill"),
    ]
    @State private var selectedBandID: String = "alpha"
    /// 音响测试当前选中的子项目 id
    @State private var selectedTestID: String = "bassSweep"
    // 门罗脑波的载波/差频状态在音频引擎中（monroeCarrierFrequency/monroeBeatFrequency），与双耳节拍独立

    private var selectedBand: BrainwaveBand {
        brainwaveBands.first { $0.id == selectedBandID } ?? brainwaveBands[2]
    }

    /// 双耳节拍当前差频所属区间
    private var currentBand: BrainwaveBand? {
        brainwaveBands.first { $0.range.contains(audio.beatFrequency) }
    }

    private let presets: [Double] = [40, 50.4, 60.2, 61.3, 75, 100.9, 120.4, 122.5, 150]
    private let beatPresets: [Double] = [2, 4, 6, 10]

    /// 门罗脑波预设（载波频率 + 差频）
    private struct MonroePreset: Identifiable {
        let id = UUID()
        let name: String
        let carrier: Double
        let beat: Double
        let icon: String
    }
    private let monroePresets: [MonroePreset] = [
        MonroePreset(name: "睡眠 Delta 德尔塔", carrier: 100, beat: 2, icon: "moon.zzz.fill"),
        MonroePreset(name: "冥想 Theta 西塔", carrier: 200, beat: 6, icon: "brain.head.profile"),
        MonroePreset(name: "放松 Alpha 阿尔法", carrier: 200, beat: 10, icon: "leaf.fill"),
        MonroePreset(name: "专注 Beta 贝塔", carrier: 200, beat: 18, icon: "target"),
    ]

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            ScrollView {
                LazyVStack(spacing: 18) {
                    headerCard
                    playButton
                    modeSection
                    if audio.soundMode == .tone {
                        frequencySection
                        presetSection
                    }
                    if audio.soundMode == .sweep {
                        sweepSection
                    }
                    if audio.soundMode == .binaural {
                        binauralSection
                    } else if audio.soundMode == .monroe {
                        monroeSection
                    } else if audio.soundMode == .speakerTest {
                        speakerTestSections
                    } else {
                        if audio.soundMode == .noise {
                            noiseSection
                        }
                        channelSection
                    }
                    volumeSection
                    standingWaveSection
                    warningSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .onChange(of: audio.frequency) { _, newValue in
            if focusedField != .frequency {
                frequencyText = formatFrequencyInput(newValue)
            }
        }
        .onChange(of: audio.leftFrequency) { _, newValue in
            if focusedField != .left { leftText = formatFrequencyInput(newValue) }
        }
        .onChange(of: audio.rightFrequency) { _, newValue in
            if focusedField != .right { rightText = formatFrequencyInput(newValue) }
        }
    }


    // MARK: - 顶部大显示卡片

    private var headerCard: some View {
        VStack(spacing: 8) {
            HStack {
                Label("测音响", systemImage: "speaker.wave.3.fill")
                    .font(.headline)
                Spacer()
                Text(audio.isPlaying ? "播放中" : "已停止")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(audio.isPlaying ? Color.green.opacity(0.85) : Color(.tertiarySystemFill),
                                in: Capsule())
            }
            Text(displayText)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            WaveformView(isPlaying: audio.isPlaying,
                         mode: audio.soundMode,
                         frequency: waveformFrequency,
                         leftFrequency: waveformLeftFrequency,
                         rightFrequency: waveformRightFrequency,
                         beatFrequency: waveformBeatFrequency,
                         noiseColor: audio.noiseColor,
                         volume: audio.volume)
                .equatable()
            Text(subtitleText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
                .card(cornerRadius: 20)
    }

    // 波形动画参数（按模式取对应频率）
    private var waveformFrequency: Double {
        audio.soundMode == .speakerTest ? audio.speakerTestFrequency
            : audio.soundMode == .sweep
            ? sqrt(max(audio.sweepStartFrequency, 1) * max(audio.sweepEndFrequency, 1))
            : audio.frequency
    }
    private var waveformLeftFrequency: Double {
        audio.soundMode == .monroe ? audio.monroeLeftFrequency : audio.leftFrequency
    }
    private var waveformRightFrequency: Double {
        audio.soundMode == .monroe ? audio.monroeRightFrequency : audio.rightFrequency
    }
    private var waveformBeatFrequency: Double {
        audio.soundMode == .monroe ? audio.monroeBeatFrequency : audio.beatFrequency
    }

    private var displayText: String {
        switch audio.soundMode {
        case .tone: return formatFrequency(audio.frequency)
        case .sweep: return "\(formatFrequency(audio.sweepStartFrequency)) → \(formatFrequency(audio.sweepEndFrequency))"
        case .binaural: return "差频 \(formatFrequency(audio.beatFrequency))"
        case .monroe: return "差频 \(formatFrequency(audio.monroeBeatFrequency))"
        case .noise: return audio.noiseColor.rawValue
        case .speakerTest: return audio.speakerTestName
        }
    }

    private var subtitleText: String {
        switch audio.soundMode {
        case .monroe:
            return "\(selectedBand.displayName) \(selectedBand.desc) · 左耳 \(formatFrequency(audio.monroeLeftFrequency)) · 右耳 \(formatFrequency(audio.monroeRightFrequency))"
        case .binaural:
            if let band = currentBand {
                return "\(band.displayName) \(band.desc) · 左耳 \(formatFrequency(audio.leftFrequency)) · 右耳 \(formatFrequency(audio.rightFrequency))"
            }
            return "左耳 \(formatFrequency(audio.leftFrequency)) · 右耳 \(formatFrequency(audio.rightFrequency))"
        case .sweep:
            return "对数扫频循环 · \(Int(audio.sweepDuration)) 秒一轮"
        case .noise:
            return audio.noiseColor.desc
        case .speakerTest:
            return audio.speakerTestDetail
        default:
            return audio.soundMode.rawValue
        }
    }

    // MARK: - 播放按钮

    private var playButton: some View {
        Button {
            audio.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: audio.isPlaying ? "stop.fill" : "play.fill")
                Text(audio.isPlaying ? "停止" : "播放")
            }
            .font(.title2.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(audio.isPlaying ? .red : .blue)
    }

    // MARK: - 模式选择

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("声音模式", icon: "waveform")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(SoundMode.allCases) { mode in
                    Button {
                        audio.soundMode = mode
                    } label: {
                        Text(mode.rawValue)
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(audio.soundMode == mode ? .blue : .secondary)
                }
            }
        }
                .card()
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.headline)
    }

    // MARK: - 纯音频率

    private var frequencySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("频率（主调节 20Hz – 1000Hz）", icon: "tuningfork")
            Slider(value: logBinding(get: { audio.frequency },
                                     set: { audio.frequency = $0 }),
                   in: log10(20.0)...log10(1000.0))
            Text("滑杆精细调节 20–1000Hz；更高频率在下方输入，最高 20000Hz。")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                TextField("频率", text: $frequencyText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .frequency)
                    .onSubmit { applyFrequencyText() }
                Text("Hz（赫兹）")
                Button("确定") { applyFrequencyText() }.buttonStyle(.bordered)
            }
            HStack(spacing: 8) {
                ForEach([-5.0, -1, -0.5, 0.5, 1, 5], id: \.self) { step in
                    Button(step > 0 ? "+\(trim(step))" : trim(step)) {
                        setFrequency(audio.frequency + step)
                    }
                    .font(.footnote)
                }
            }
            .buttonStyle(.bordered)
            HStack {
                Button("÷2") { setFrequency(audio.frequency / 2) }
                Spacer()
                Button("×2") { setFrequency(audio.frequency * 2) }
            }
            .buttonStyle(.bordered)
        }
                .card()
    }

    private func trim(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%.0fHz", v) : String(format: "%.1fHz", v)
    }

    private func logBinding(get: @escaping () -> Double,
                            set: @escaping (Double) -> Void) -> Binding<Double> {
        Binding(get: { log10(min(max(get(), 20), 1000)) },
                set: { set(pow(10, $0)) })
    }

    private func setFrequency(_ value: Double) {
        audio.frequency = min(max(value, 20), 20000)
    }

    private func applyFrequencyText() {
        if let value = Double(frequencyText) { setFrequency(value) }
        frequencyText = formatFrequencyInput(audio.frequency)
        focusedField = nil
    }

    // MARK: - 共振预设

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("房间共振参考预设", icon: "house.fill")
            Text("按 3.4m × 2.85m × 2.8m 估算：50.4、100.9Hz（长边），60.2、120.4Hz（宽边），61.3、122.5Hz（层高）。宽边与层高都接近 60Hz，双重共振放大更明显。")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach(presets, id: \.self) { preset in
                    Button(formatFrequency(preset)) { setFrequency(preset) }
                        .buttonStyle(.bordered)
                        .tint(abs(audio.frequency - preset) < 0.5 ? .blue : .secondary)
                }
            }
        }
                .card()
    }

    // MARK: - 扫频

    private var sweepSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("扫频设置（循环）", icon: "arrow.up.right")
            labeledSlider("起始频率", value: formatFrequency(audio.sweepStartFrequency),
                          binding: logBinding(get: { audio.sweepStartFrequency },
                                              set: { audio.sweepStartFrequency = $0 }),
                          range: log10(20.0)...log10(1000.0))
            labeledSlider("结束频率", value: formatFrequency(audio.sweepEndFrequency),
                          binding: logBinding(get: { audio.sweepEndFrequency },
                                              set: { audio.sweepEndFrequency = $0 }),
                          range: log10(20.0)...log10(1000.0))
            labeledSlider("时长", value: "\(Int(audio.sweepDuration)) 秒",
                          binding: $audio.sweepDuration, range: 5...60, step: 1)
            HStack(spacing: 10) {
                Button("20 → 200Hz") {
                    audio.sweepStartFrequency = 20; audio.sweepEndFrequency = 200; audio.sweepDuration = 30
                }
                Button("200 → 20Hz") {
                    audio.sweepStartFrequency = 200; audio.sweepEndFrequency = 20; audio.sweepDuration = 30
                }
                Button("20 → 1000Hz") {
                    audio.sweepStartFrequency = 20; audio.sweepEndFrequency = 1000
                }
            }
            .buttonStyle(.bordered)
            .font(.footnote)
        }
                .card()
    }

    private func labeledSlider(_ title: String, value: String,
                               binding: Binding<Double>,
                               range: ClosedRange<Double>, step: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
            if let step {
                Slider(value: binding, in: range, step: step)
            } else {
                Slider(value: binding, in: range)
            }
        }
    }

    // MARK: - 双耳节拍（左右耳自由调节，独立模式）

    private var binauralSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("双耳节拍", icon: "headphones")
            Text("左右耳频率分别调节，大脑会感知到差频节拍。戴耳机效果最好；立体声音响也可以，但差频感知会弱一些。")
                .font(.footnote).foregroundStyle(.secondary)
            binauralFreeSection
        }
                .card()
    }

    // MARK: - 门罗脑波（脑波区间调节，独立模式）

    private var monroeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("门罗脑波", icon: "brain.head.profile")
            Text("按脑波区间调节差频：左耳为载波频率，右耳自动等于载波加差频。戴耳机效果最好；立体声音响也可以，但差频感知会弱一些。")
                .font(.footnote).foregroundStyle(.secondary)
            monroeBandSection
        }
                .card()
    }

    // MARK: 门罗脑波区间调节

    private var monroeBandSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 五个脑波区间选择
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(brainwaveBands) { band in
                    Button {
                        selectedBandID = band.id
                        // 差频夹到新区间内（超出则取区间中点附近）
                        if !band.range.contains(audio.monroeBeatFrequency) {
                            let mid = (band.range.lowerBound + band.range.upperBound) / 2
                            audio.monroeBeatFrequency = (mid * 10).rounded() / 10
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Label("\(band.displayName) \(band.rangeText)", systemImage: band.icon)
                                .font(.subheadline.bold())
                            Text(band.desc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(selectedBandID == band.id ? .purple : .secondary)
                }
            }

            // 差频滑杆（限定在所选区间内，步进 0.1Hz）
            labeledSlider("差频（节拍）", value: formatFrequency(audio.monroeBeatFrequency),
                          binding: $audio.monroeBeatFrequency,
                          range: selectedBand.range, step: 0.1)
            HStack {
                Text("当前区间")
                Spacer()
                Text("\(selectedBand.displayName) · \(selectedBand.desc)（\(selectedBand.rangeText)）")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)

            // 载波频率（左耳基准 100–400Hz），右耳自动 = 左耳 + 差频
            labeledSlider("载波频率（左耳）", value: formatFrequency(audio.monroeCarrierFrequency),
                          binding: $audio.monroeCarrierFrequency,
                          range: 100...400, step: 1)
            HStack {
                Text("左耳 \(formatFrequency(audio.monroeLeftFrequency))")
                Spacer()
                Text("右耳 \(formatFrequency(audio.monroeRightFrequency))")
            }
            .font(.footnote).foregroundStyle(.secondary)

            Divider()

            // 门罗预设（点选自动切到对应区间）
            Text("门罗预设").font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(monroePresets) { preset in
                    Button {
                        audio.monroeCarrierFrequency = preset.carrier
                        audio.monroeBeatFrequency = preset.beat
                        if let band = brainwaveBands.first(where: { $0.range.contains(preset.beat) }) {
                            selectedBandID = band.id
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Label(preset.name, systemImage: preset.icon)
                                .font(.subheadline.bold())
                            Text("载波 \(Int(preset.carrier))Hz · 差频 \(Int(preset.beat))Hz")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(isMonroeActive(preset) ? .purple : .secondary)
                }
            }
        }
    }

    // MARK: 双耳节拍左右耳分别调节

    private var binauralFreeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            earControl(title: "左耳频率", icon: "ear.fill",
                       frequency: audio.leftFrequency,
                       binding: logBinding(get: { audio.leftFrequency },
                                           set: { audio.leftFrequency = $0 }),
                       text: $leftText, field: .left) {
                if let v = Double(leftText) { audio.leftFrequency = clampEar(v) }
                leftText = formatFrequencyInput(audio.leftFrequency)
                focusedField = nil
            }
            earControl(title: "右耳频率", icon: "ear.fill",
                       frequency: audio.rightFrequency,
                       binding: logBinding(get: { audio.rightFrequency },
                                           set: { audio.rightFrequency = $0 }),
                       text: $rightText, field: .right) {
                if let v = Double(rightText) { audio.rightFrequency = clampEar(v) }
                rightText = formatFrequencyInput(audio.rightFrequency)
                focusedField = nil
            }

            HStack {
                Text("差频（节拍）")
                Spacer()
                Text(formatFrequency(audio.beatFrequency))
                    .font(.title3.bold()).monospacedDigit()
            }
            if let band = currentBand {
                Text("所属区间：\(band.displayName) · \(band.desc)（\(band.rangeText)）")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("所属区间：不在常用脑波区间内")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text("差频预设").font(.footnote).foregroundStyle(.secondary)
                ForEach(beatPresets, id: \.self) { beat in
                    Button("\(Int(beat))Hz") {
                        audio.rightFrequency = audio.leftFrequency + beat
                    }
                    .font(.footnote)
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private func isMonroeActive(_ preset: MonroePreset) -> Bool {
        abs(audio.monroeCarrierFrequency - preset.carrier) < 0.5
            && abs(audio.monroeBeatFrequency - preset.beat) < 0.5
    }

    private func clampEar(_ v: Double) -> Double { min(max(v, 20), 20000) }

    private func earControl(title: String, icon: String, frequency: Double,
                            binding: Binding<Double>, text: Binding<String>,
                            field: Field, onSubmit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(formatFrequency(frequency)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: binding, in: log10(20.0)...log10(1000.0))
            HStack {
                TextField(title, text: text)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: field)
                    .onSubmit(onSubmit)
                Text("Hz（赫兹）")
                Button("确定", action: onSubmit).buttonStyle(.bordered)
            }
        }
    }

    // MARK: - 音响测试（独立模式，子项目列表）

    /// 点选子项目：选中并开始播放（点哪个播哪个）
    private func playTest(id: String, name: String, detail: String,
                          signal: SpeakerTestSignal, frequency: Double = 50,
                          sweepStart: Double = 20, sweepEnd: Double = 200) {
        selectedTestID = id
        audio.selectSpeakerTest(name: name, detail: detail, signal: signal,
                                frequency: frequency,
                                sweepStart: sweepStart, sweepEnd: sweepEnd)
        if !audio.isPlaying { audio.start() }
    }

    private func testButton(id: String, title: String, subtitle: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(title).font(.subheadline.bold())
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.bordered)
        .tint(selectedTestID == id ? .blue : .secondary)
    }

    private var speakerTestSections: some View {
        LazyVStack(spacing: 18) {
            bassDiveSection
            instrumentSection
            djSection
            roomSection
            simulationSection
        }
    }

    // 1. 低音下潜测试
    private var bassDiveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("低音下潜测试", icon: "arrow.down.to.line")
            Text("听音响最低能出到多少 Hz：扫频时记下声音消失/变弱的频率，就是下潜极限；逐个点频听有无失真、箱体共振异响。先小音量，低频大音量伤喇叭。")
                .font(.footnote).foregroundStyle(.secondary)
            testButton(id: "bassSweep", title: "低音扫频 20–200Hz",
                       subtitle: "缓慢扫频，听下潜极限和共振点") {
                playTest(id: "bassSweep", name: "低音下潜扫频",
                         detail: "20–200Hz 缓慢扫频，听最低能出到多少 Hz",
                         signal: .sweep, sweepStart: 20, sweepEnd: 200)
            }
            labeledSlider("扫频时长", value: "\(Int(audio.speakerTestSweepDuration)) 秒",
                          binding: $audio.speakerTestSweepDuration, range: 10...60, step: 5)
            Text("逐个频率点测试（点哪个播哪个）：")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                ForEach([20.0, 25, 30, 35, 40, 45, 50, 60, 80, 100], id: \.self) { freq in
                    Button("\(Int(freq))Hz") {
                        playTest(id: "bass\(Int(freq))", name: "低音点频 \(Int(freq))Hz",
                                 detail: "听有无声音、失真或箱体异响",
                                 signal: .tone, frequency: freq)
                    }
                    .buttonStyle(.bordered)
                    .tint(selectedTestID == "bass\(Int(freq))" ? .blue : .secondary)
                }
            }
        }
        .card()
    }

    // 2. 乐器低频测试
    private struct InstrumentTest: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let signal: SpeakerTestSignal
        let frequency: Double
    }
    private let instrumentTests: [InstrumentTest] = [
        InstrumentTest(id: "bassE1", title: "贝斯吉他 E1", subtitle: "41.2Hz 最低音", signal: .harmonic, frequency: 41.2),
        InstrumentTest(id: "bassA1", title: "贝斯吉他 A1", subtitle: "55Hz", signal: .harmonic, frequency: 55),
        InstrumentTest(id: "celloE1", title: "低音提琴 E1", subtitle: "41.2Hz", signal: .harmonic, frequency: 41.2),
        InstrumentTest(id: "pianoA0", title: "钢琴 A0", subtitle: "27.5Hz 最低键", signal: .harmonic, frequency: 27.5),
        InstrumentTest(id: "pianoC2", title: "钢琴 C2", subtitle: "65.4Hz", signal: .harmonic, frequency: 65.4),
        InstrumentTest(id: "kick", title: "底鼓", subtitle: "约55Hz 每秒一击", signal: .kick, frequency: 55),
        InstrumentTest(id: "808-40", title: "808 低音", subtitle: "40Hz 长音", signal: .eight08, frequency: 40),
        InstrumentTest(id: "808-50", title: "808 低音", subtitle: "50Hz 长音", signal: .eight08, frequency: 50),
        InstrumentTest(id: "808-60", title: "808 低音", subtitle: "60Hz 长音", signal: .eight08, frequency: 60),
        InstrumentTest(id: "organ", title: "管风琴低音", subtitle: "32Hz", signal: .harmonic, frequency: 32),
    ]

    private var instrumentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("乐器低频测试", icon: "guitars.fill")
            Text("正弦加谐波合成模拟乐器最低音，听音响能不能还原真实乐器的低频，有无发虚、失真。底鼓是衰减包络模拟鼓声，808 是长音低音。")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(instrumentTests) { item in
                    testButton(id: item.id, title: item.title, subtitle: item.subtitle) {
                        playTest(id: item.id, name: "\(item.title) \(item.subtitle)",
                                 detail: "乐器低频模拟，听还原和失真",
                                 signal: item.signal, frequency: item.frequency)
                    }
                }
            }
        }
        .card()
    }

    // 3. DJ / 舞台测试音
    private var djSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("DJ / 舞台测试音", icon: "music.note.list")
            Text("演出前校准用的测试音：粉红噪声调均衡和声压，1kHz 做电平参考，声道识别确认左右没接反，相位测试查接线极性，全频扫频查异响。")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                testButton(id: "djPink", title: "粉红噪声校准", subtitle: "调均衡/声压") {
                    playTest(id: "djPink", name: "粉红噪声校准",
                             detail: "听各频段是否均衡，调 EQ 和音量",
                             signal: .pinkNoise)
                }
                testButton(id: "dj1k", title: "1kHz 参考音", subtitle: "电平参考") {
                    playTest(id: "dj1k", name: "1kHz 参考音",
                             detail: "标准参考音，对电平用",
                             signal: .tone, frequency: 1000)
                }
                testButton(id: "djChannel", title: "左右声道识别", subtitle: "左880Hz/右1320Hz 交替") {
                    playTest(id: "djChannel", name: "左右声道识别",
                             detail: "左声道低滴声、右声道高滴声，确认没接反",
                             signal: .channelID)
                }
                testButton(id: "djFullSweep", title: "全频扫频", subtitle: "20–20000Hz 查异响") {
                    playTest(id: "djFullSweep", name: "全频段扫频",
                             detail: "20–20000Hz，听有无异响/共振，高频小音量",
                             signal: .sweep, sweepStart: 20, sweepEnd: 20000)
                }
            }
            Divider()
            Text("相位测试（80Hz）：同相时低音饱满有力；切到反相，低音应明显变弱/消失（两边互相抵消）。如果同相反而没低音、反相才有，说明一边接线极性反了。")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("同相播放") {
                    audio.phaseInverted = false
                    playTest(id: "djPhase", name: "相位测试 · 同相",
                             detail: "80Hz 同相，低音应饱满",
                             signal: .phaseTone, frequency: 80)
                }
                .buttonStyle(.bordered)
                .tint(selectedTestID == "djPhase" && !audio.phaseInverted ? .blue : .secondary)
                Button("反相播放") {
                    audio.phaseInverted = true
                    playTest(id: "djPhase", name: "相位测试 · 反相",
                             detail: "80Hz 反相，低音应变弱/消失",
                             signal: .phaseTone, frequency: 80)
                }
                .buttonStyle(.bordered)
                .tint(selectedTestID == "djPhase" && audio.phaseInverted ? .orange : .secondary)
            }
        }
        .card()
    }

    // 4. 房间驻波测试
    private var roomSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("房间驻波测试", icon: "house.fill")
            Text("你的房间 3.4×2.85×2.8m 共振频率一键播：50.4/100.9（长边）、60.2/120.4（宽边）、61.3/122.5Hz（层高）。播放后在房间里移动，墙角最响、中间最弱就是驻波。")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach([50.4, 60.2, 61.3, 100.9, 120.4, 122.5], id: \.self) { freq in
                    Button(formatFrequency(freq)) {
                        playTest(id: "room\(freq)", name: "驻波 \(formatFrequency(freq))",
                                 detail: "移动位置对比墙角和房间中间",
                                 signal: .tone, frequency: freq)
                    }
                    .buttonStyle(.bordered)
                    .tint(selectedTestID == "room\(freq)" ? .blue : .secondary)
                }
            }
        }
        .card()
    }


    // 5. 试音模拟（合成模拟试音曲目的低频效果，非原曲音频）
    private var simulationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("试音模拟", icon: "waveform.path.ecg")
            Text("用合成声音模拟试音曲目的效果，不是原曲音频、也不是原曲旋律：安静后深低音突然进入、低音提琴拨弦、男低音长音、立体声乐器编排、现场鼓组、808 电子低音节奏、人声清唱、弦乐群合奏。点哪个播哪个，循环播放；先小音量，低频段慢慢加。")
                .font(.footnote).foregroundStyle(.secondary)
            testButton(id: "simDeepBass", title: "深低音下潜模拟",
                       subtitle: "安静 3 秒后 33–49Hz 低音脉冲阶梯进入") {
                playTest(id: "simDeepBass", name: "深低音下潜模拟",
                         detail: "合成模拟：听下潜深度、音高清晰度、收尾控制力",
                         signal: .deepBassSim, frequency: 41.2)
            }
            testButton(id: "simDoubleBass", title: "低音提琴拨弦模拟",
                       subtitle: "E1–A1–B1–E2 低音琶音，拨弦衰减") {
                playTest(id: "simDoubleBass", name: "低音提琴拨弦模拟",
                         detail: "合成模拟：听低频质感和琴弦弹性",
                         signal: .doubleBassPluck, frequency: 41.2)
            }
            testButton(id: "simBassVoice", title: "男低音人声模拟",
                       subtitle: "C2–E2 共振峰合成长音，带颤音") {
                playTest(id: "simBassVoice", name: "男低音人声模拟",
                         detail: "合成模拟：听人声低频厚度和下潜",
                         signal: .bassVoice, frequency: 73.4)
            }
            testButton(id: "simStereo", title: "立体声乐器片段模拟",
                       subtitle: "约20秒循环：低音提琴偏左/钢琴偏右/沙锤左右交替/弦乐铺底") {
                playTest(id: "simStereo", name: "立体声乐器片段模拟",
                         detail: "合成模拟：听乐器位置是否清晰分开、声场宽度和层次",
                         signal: .stereoEnsemble, frequency: 220)
            }
            testButton(id: "simDrums", title: "现场鼓组模拟",
                       subtitle: "底鼓+军鼓+踩镲节奏型，约100BPM") {
                playTest(id: "simDrums", name: "现场鼓组模拟",
                         detail: "合成模拟：听打击力度、速度感和镲片高频质感",
                         signal: .liveDrums, frequency: 55)
            }
            testButton(id: "simTrap808", title: "808 电子低音节奏模拟",
                       subtitle: "808 长低音+电子鼓点，末尾踩镲滚奏") {
                playTest(id: "simTrap808", name: "808 电子低音节奏模拟",
                         detail: "合成模拟：听超低频量感和控制力，低音是否糊成一团",
                         signal: .trap808, frequency: 43.65)
            }
            testButton(id: "simVocal", title: "人声清唱模拟",
                       subtitle: "中频共振峰旋律长音，元音轮换带齿音") {
                playTest(id: "simVocal", name: "人声清唱模拟",
                         detail: "合成模拟：听人声清晰度、齿音是否刺耳",
                         signal: .vocalSolo, frequency: 261.63)
            }
            testButton(id: "simStrings", title: "弦乐群模拟",
                       subtitle: "多声部弦乐合奏长音和弦，左右展开") {
                playTest(id: "simStrings", name: "弦乐群模拟",
                         detail: "合成模拟：听中高频细腻度、合奏厚度和声场宽度",
                         signal: .stringEnsemble, frequency: 329.63)
            }
            Text("判断参考：深低音能听出音高变化、不轰成一团，说明下潜和控制力好；拨弦有弹性、衰减自然，说明低频质感好；男低音厚实不发虚，说明中低频衔接好；立体声片段里低音提琴在左、钢琴在右、沙锤左右跳、弦乐铺满背景，各乐器位置清晰不粘连，说明声场定位和左右分离度好；鼓组打击干脆、收尾不拖，说明速度感好；808 低音量感足但音高可辨，说明超低频控制力好；清唱人声清晰、齿音不刺，说明中高频干净；弦乐群细腻顺滑、不毛刺，说明中高频质感好。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }


    // MARK: - 噪声（子模式：噪声颜色）

    private func noiseTint(_ color: NoiseColor) -> Color {
        switch color {
        case .white: return .gray.opacity(0.7)
        case .pink: return .pink
        case .brown: return .brown
        case .blue: return .blue
        case .violet: return .purple
        case .grey: return .gray
        }
    }

    private var noiseSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("噪声颜色", icon: "waveform.badge.plus")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(NoiseColor.allCases) { color in
                    Button {
                        audio.noiseColor = color
                    } label: {
                        VStack(spacing: 4) {
                            Text(color.rawValue)
                                .font(.subheadline.bold())
                            Text(color.desc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(audio.noiseColor == color ? noiseTint(color) : .secondary)
                }
            }
            Text("当前：\(audio.noiseColor.rawValue) — \(audio.noiseColor.desc)。各色噪声已归一化到相近响度，切换时注意音量，蓝/紫噪声高频尖锐请小音量。")
                .font(.footnote).foregroundStyle(.secondary)
        }
                .card()
    }

    // MARK: - 声道 / 音量

    private var channelSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("声道", icon: "hifispeaker.2.fill")
            Picker("声道", selection: $audio.channelMode) {
                ForEach(ChannelMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            if audio.channelMode == .alternate {
                Text("交替测试：左右声道每秒轮换，方便分辨哪边在响。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
                .card()
    }

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("音量", icon: "speaker.wave.2.fill")
                Spacer()
                Text("\(Int(audio.volume * 100))%").monospacedDigit()
            }
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $audio.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
                .card()
    }

    // MARK: - 说明卡片

    private var standingWaveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("驻波测试", icon: "waveform.path")
            Text("播放 40–150Hz 纯音或 20→200Hz 扫频，在房间里慢慢移动对比：贴墙、墙角通常最响，房间中间通常最弱。某个频率在墙角轰头、到中间变弱，就是驻波在放大。床头尽量避开最响的贴墙点。")
                .font(.footnote).foregroundStyle(.secondary)
        }
                .card()
    }

    private var warningSection: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("注意：高频和大音量刺耳，可能伤耳朵和音响。先小音量再慢慢加；不舒服立刻停止。50Hz 以下大音量也可能损坏小喇叭。")
                .font(.footnote).foregroundStyle(.secondary)
        }
                .card()
    }

    // MARK: - 格式化

    private func formatFrequency(_ value: Double) -> String {
        if value >= 1000 { return String(format: "%.2f kHz", value / 1000) }
        return String(format: "%.1f Hz", value)
    }

    private func formatFrequencyInput(_ value: Double) -> String {
        value == value.rounded() ? String(format: "%.0f", value)
                                 : String(format: "%.1f", value)
    }
}

#Preview {
    ContentView()
}
