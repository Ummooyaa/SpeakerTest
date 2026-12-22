import SwiftUI

struct ContentView: View {
    @StateObject private var audio = AudioEngineManager()
    @State private var frequencyText: String = "49"
    @FocusState private var frequencyFieldFocused: Bool

    private let presets: [Double] = [40, 50.4, 60.2, 61.3, 75, 100.9, 120.4, 122.5, 150]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    frequencyDisplay
                    playButton
                    modeSection
                    if audio.soundMode == .tone {
                        frequencySection
                        presetSection
                    }
                    if audio.soundMode == .sweep {
                        sweepSection
                    }
                    channelSection
                    volumeSection
                    standingWaveSection
                    warningSection
                }
                .padding()
            }
            .navigationTitle("测音响")
        }
        .onChange(of: audio.frequency) { _, newValue in
            if !frequencyFieldFocused {
                frequencyText = formatFrequencyInput(newValue)
            }
        }
    }

    // MARK: - 频率大字显示

    private var frequencyDisplay: some View {
        VStack(spacing: 4) {
            Text(displayText)
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(audio.isPlaying ? "播放中" : "已停止")
                .font(.subheadline)
                .foregroundStyle(audio.isPlaying ? .green : .secondary)
        }
        .padding(.top, 8)
    }

    private var displayText: String {
        switch audio.soundMode {
        case .tone:
            return formatFrequency(audio.frequency)
        case .sweep:
            return "\(formatFrequency(audio.sweepStartFrequency)) → \(formatFrequency(audio.sweepEndFrequency))"
        case .pinkNoise:
            return "粉红噪声"
        case .whiteNoise:
            return "白噪声"
        }
    }

    // MARK: - 播放按钮

    private var playButton: some View {
        Button {
            audio.toggle()
        } label: {
            Label(audio.isPlaying ? "停止" : "播放",
                  systemImage: audio.isPlaying ? "stop.fill" : "play.fill")
                .font(.title2.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .tint(audio.isPlaying ? .red : .accentColor)
    }

    // MARK: - 模式选择

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("声音模式").font(.headline)
            Picker("声音模式", selection: $audio.soundMode) {
                ForEach(SoundMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - 频率调节

    private var frequencySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("频率（主调节 20Hz – 1000Hz）").font(.headline)

            // 对数滑杆只覆盖低频主调节区，低频段更精细；更高频率用下方数字输入
            Slider(value: logFrequencyBinding,
                   in: log10(20.0)...log10(1000.0))
            Text("滑杆精细调节 20–1000Hz；需要更高频率时，在下方输入框填数字，最高可到 20000Hz。")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack {
                TextField("频率", text: $frequencyText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .focused($frequencyFieldFocused)
                    .onSubmit { applyFrequencyText() }
                Text("Hz").foregroundStyle(.secondary)
                Button("确定") { applyFrequencyText() }
                    .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                Button("-5Hz") { setFrequency(audio.frequency - 5) }
                Button("-1Hz") { setFrequency(audio.frequency - 1) }
                Button("-0.5Hz") { setFrequency(audio.frequency - 0.5) }
                Button("+0.5Hz") { setFrequency(audio.frequency + 0.5) }
                Button("+1Hz") { setFrequency(audio.frequency + 1) }
                Button("+5Hz") { setFrequency(audio.frequency + 5) }
            }
            .buttonStyle(.bordered)
            .font(.footnote)

            HStack {
                Button("÷2") { setFrequency(audio.frequency / 2) }
                Spacer()
                Button("×2") { setFrequency(audio.frequency * 2) }
            }
            .buttonStyle(.bordered)
        }
    }

    private var logFrequencyBinding: Binding<Double> {
        Binding(
            get: { log10(min(max(audio.frequency, 20), 1000)) },
            set: { audio.frequency = pow(10, $0) }
        )
    }

    private var logSweepStartBinding: Binding<Double> {
        Binding(
            get: { log10(min(max(audio.sweepStartFrequency, 20), 1000)) },
            set: { audio.sweepStartFrequency = pow(10, $0) }
        )
    }

    private var logSweepEndBinding: Binding<Double> {
        Binding(
            get: { log10(min(max(audio.sweepEndFrequency, 20), 1000)) },
            set: { audio.sweepEndFrequency = pow(10, $0) }
        )
    }

    private func setFrequency(_ value: Double) {
        audio.frequency = min(max(value, 20), 20000)
    }

    private func applyFrequencyText() {
        if let value = Double(frequencyText) {
            setFrequency(value)
        }
        frequencyText = formatFrequencyInput(audio.frequency)
        frequencyFieldFocused = false
    }

    // MARK: - 预设

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("房间共振参考预设").font(.headline)
            Text("按 3.4m × 2.85m × 2.8m 房间估算：50.4、100.9Hz（长边），60.2、120.4Hz（宽边），61.3、122.5Hz（层高）。宽边与层高共振都接近 60Hz，会形成双重共振、放大更明显。实际以扫频和移动位置对比为准。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach(presets, id: \.self) { preset in
                    Button(formatFrequency(preset)) {
                        setFrequency(preset)
                    }
                    .buttonStyle(.bordered)
                    .tint(abs(audio.frequency - preset) < 0.5 ? .accentColor : .secondary)
                }
            }
        }
    }

    // MARK: - 扫频设置

    private var sweepSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("扫频设置（循环播放）").font(.headline)

            HStack {
                Text("起始频率")
                Spacer()
                Text(formatFrequency(audio.sweepStartFrequency)).monospacedDigit()
            }
            Slider(value: logSweepStartBinding, in: log10(20.0)...log10(1000.0))

            HStack {
                Text("结束频率")
                Spacer()
                Text(formatFrequency(audio.sweepEndFrequency)).monospacedDigit()
            }
            Slider(value: logSweepEndBinding, in: log10(20.0)...log10(1000.0))

            HStack {
                Text("时长")
                Spacer()
                Text("\(Int(audio.sweepDuration)) 秒").monospacedDigit()
            }
            Slider(value: $audio.sweepDuration, in: 5...60, step: 1)

            HStack(spacing: 10) {
                Button("20 → 200Hz") {
                    audio.sweepStartFrequency = 20
                    audio.sweepEndFrequency = 200
                    audio.sweepDuration = 30
                }
                Button("200 → 20Hz") {
                    audio.sweepStartFrequency = 200
                    audio.sweepEndFrequency = 20
                    audio.sweepDuration = 30
                }
                Button("20 → 1000Hz") {
                    audio.sweepStartFrequency = 20
                    audio.sweepEndFrequency = 1000
                }
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - 声道

    private var channelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("声道").font(.headline)
            Picker("声道", selection: $audio.channelMode) {
                ForEach(ChannelMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            if audio.channelMode == .alternate {
                Text("交替测试：左右声道每秒轮换播放，方便分辨哪边在响。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 音量

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("音量").font(.headline)
                Spacer()
                Text("\(Int(audio.volume * 100))%").monospacedDigit()
            }
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $audio.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 驻波测试说明

    private var standingWaveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("驻波测试", systemImage: "waveform.path")
                .font(.headline)
            Text("播放 40–150Hz 纯音或 20→200Hz 扫频，在房间里慢慢移动位置对比：贴墙、墙角通常最响，房间中间通常最弱。某个频率在墙角明显轰头、到中间又变弱，就是房间驻波在放大。床头和听音位置尽量避开最响的墙角/贴墙点。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 提醒

    private var warningSection: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("注意：高频和大音量很刺耳，可能伤耳朵和音响。先把音量调小再播放，慢慢往上加；听着不舒服立刻停止。低频（50Hz 以下）大音量也可能损坏小音响喇叭。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 格式化

    private func formatFrequency(_ value: Double) -> String {
        if value >= 1000 {
            return String(format: "%.2f kHz", value / 1000)
        }
        return String(format: "%.1f Hz", value)
    }

    private func formatFrequencyInput(_ value: Double) -> String {
        if value == value.rounded() {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}

#Preview {
    ContentView()
}
