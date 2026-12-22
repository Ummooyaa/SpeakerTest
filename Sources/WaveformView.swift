import SwiftUI

// MARK: - 真实波形 + 频谱（根据实际输出样本绘制）

/// 顶部卡片的实时可视化：上半部分是左右声道真实波形（青=左、粉=右，
/// 取最近约 93ms 样本做 min/max 包络，带过零触发对齐），
/// 下半部分是 32 频段对数频谱柱（20Hz–16kHz，低频段细化）。
/// 播放时 15fps 读取引擎环形缓冲快照；未播放时静态绘制，不启动 TimelineView。
struct RealWaveformView: View {
    /// 只持有引用不观察，避免 @Published 变化引起额外重绘；刷新由 TimelineView 驱动
    let audio: AudioEngineManager
    let isPlaying: Bool

    var body: some View {
        Group {
            if isPlaying {
                TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { _ in
                    visualization(audio.visualizationSnapshot())
                }
            } else {
                visualization(.empty)
            }
        }
        .accessibilityHidden(true)
    }

    private func visualization(_ snap: AudioVisualizationSnapshot) -> some View {
        VStack(spacing: 4) {
            waveformCanvas(snap)
                .frame(height: 72)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) {
                        legendDot(color: .cyan, text: "左")
                        legendDot(color: .pink, text: "右")
                    }
                    .padding(6)
                }
                .overlay(alignment: .topTrailing) {
                    if isPlaying {
                        Text(String(format: "峰值 %.0f dB", snap.peakDB))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                }
            spectrumCanvas(snap)
                .frame(height: 58)
            frequencyLabels
                .frame(height: 12)
        }
    }

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: 波形（左右声道包络叠加）

    private func waveformCanvas(_ snap: AudioVisualizationSnapshot) -> some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: rect, cornerRadius: 10),
                         with: .color(Color.primary.opacity(0.04)))
            // 网格：水平四等分 + 垂直八等分，中心线稍亮
            var grid = Path()
            for i in 1..<4 {
                let y = size.height * CGFloat(i) / 4
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            for i in 1..<8 {
                let x = size.width * CGFloat(i) / 8
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.stroke(grid, with: .color(Color.primary.opacity(0.07)), lineWidth: 1)
            var center = Path()
            center.move(to: CGPoint(x: 0, y: size.height / 2))
            center.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(center, with: .color(Color.primary.opacity(0.18)), lineWidth: 1)

            // 右声道先画，左声道后画；同相重叠处颜色叠加可辨
            drawChannel(context: context, size: size,
                        mins: snap.rightMin, maxs: snap.rightMax, color: .pink)
            drawChannel(context: context, size: size,
                        mins: snap.leftMin, maxs: snap.leftMax, color: .cyan)
        }
    }

    private func drawChannel(context: GraphicsContext, size: CGSize,
                             mins: [Float], maxs: [Float], color: Color) {
        let count = min(mins.count, maxs.count)
        guard count > 1 else { return }
        let midY = size.height / 2
        let amp = size.height * 0.46
        func point(_ i: Int, _ value: Float) -> CGPoint {
            CGPoint(x: size.width * CGFloat(i) / CGFloat(count - 1),
                    y: midY - amp * CGFloat(min(max(value, -1), 1)))
        }
        // 包络填充：上沿 max 正向、下沿 min 反向闭合
        var envelope = Path()
        envelope.move(to: point(0, maxs[0]))
        for i in 1..<count { envelope.addLine(to: point(i, maxs[i])) }
        for i in stride(from: count - 1, through: 0, by: -1) {
            envelope.addLine(to: point(i, mins[i]))
        }
        envelope.closeSubpath()
        context.fill(envelope, with: .color(color.opacity(isPlaying ? 0.26 : 0.10)))
        // 中线（min/max 中点）描边，低频纯音时就是实际正弦形状
        var line = Path()
        for i in 0..<count {
            let p = point(i, (mins[i] + maxs[i]) / 2)
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        context.stroke(line,
                       with: .color(color.opacity(isPlaying ? 0.95 : 0.45)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
    }

    // MARK: 频谱（32 频段对数柱）

    private func spectrumCanvas(_ snap: AudioVisualizationSnapshot) -> some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: rect, cornerRadius: 10),
                         with: .color(Color.primary.opacity(0.04)))
            // 横向参考线（约 -18 / -36 dB 位置）
            var grid = Path()
            for ratio in [CGFloat(0.33), CGFloat(0.66)] {
                let y = size.height * ratio
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(Color.primary.opacity(0.07)), lineWidth: 1)

            let bands = snap.spectrum.count
            guard bands > 0 else { return }
            let spacing: CGFloat = 2
            let barWidth = (size.width - spacing * CGFloat(bands - 1)) / CGFloat(bands)
            for i in 0..<bands {
                let level = CGFloat(min(max(snap.spectrum[i], 0), 1))
                let barHeight = max(level * (size.height - 6), isPlaying ? 1.5 : 1)
                let x = CGFloat(i) * (barWidth + spacing)
                let barRect = CGRect(x: x, y: size.height - barHeight,
                                     width: barWidth, height: barHeight)
                // 低频青 → 中频蓝紫 → 高频粉
                let hue = 0.52 + 0.40 * Double(i) / Double(max(bands - 1, 1))
                let color = Color(hue: hue, saturation: 0.85, brightness: 0.95)
                context.fill(Path(roundedRect: barRect, cornerRadius: min(barWidth / 2, 3)),
                             with: .color(color.opacity(isPlaying ? 0.92 : 0.35)))
            }
        }
    }

    /// 频谱横轴刻度（按对数位置摆放）
    private var frequencyLabels: some View {
        GeometryReader { geo in
            let labels: [(String, Double)] = [
                ("20", 20), ("50", 50), ("100", 100), ("500", 500),
                ("1k", 1000), ("5k", 5000), ("16k", 16000),
            ]
            ForEach(Array(labels.enumerated()), id: \.offset) { _, item in
                let ratio = log(item.1 / 20.0) / log(16000.0 / 20.0)
                Text(item.0)
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .position(x: min(max(geo.size.width * CGFloat(ratio), 12),
                                     geo.size.width - 14),
                              y: 6)
            }
        }
    }
}
