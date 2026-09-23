import SwiftUI
import GrainTorrent

/// Центр экрана подготовки.
///
/// Пока пиров ищут, от центра расходятся волны — видно, что приложение
/// работает, хотя процентов ещё нет. Потом волны сменяются кольцом буфера,
/// а в конце — галочкой.
struct StageOrb: View {
    enum Phase: Equatable {
        case connecting, searching, buffering, ready, failed
    }

    let stage: Phase
    let progress: Double

    private var isWaiting: Bool { stage == .connecting || stage == .searching }

    var body: some View {
        ZStack {
            if isWaiting {
                Pulses()
                    .transition(.opacity)
            }

            Circle()
                .stroke(Palette.raised.opacity(0.8), lineWidth: 10)
                .padding(18)

            if stage == .buffering || stage == .ready {
                Circle()
                    .trim(from: 0, to: stage == .ready ? 1 : max(0.02, progress))
                    .stroke(
                        AngularGradient(
                            colors: [Palette.lamp.opacity(0.6), Palette.lamp],
                            center: .center, startAngle: .degrees(0), endAngle: .degrees(360)
                        ),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: Palette.lamp.opacity(0.55), radius: 12)
                    .padding(18)
                    .animation(.easeOut(duration: 0.6), value: progress)
                    .transition(.opacity)
            }

            center
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .id(stage)
        }
        .animation(Motion.spring, value: stage)
    }

    @ViewBuilder
    private var center: some View {
        switch stage {
        case .connecting:
            icon("bolt.fill")
        case .searching:
            icon("antenna.radiowaves.left.and.right")
                .symbolEffect(.variableColor.iterative, options: .repeating)
        case .buffering:
            Text("\(Int((progress * 100).rounded()))%")
                .font(.system(size: 38, weight: .heavy, design: .rounded).monospacedDigit())
                .contentTransition(.numericText(value: progress))
                .animation(Motion.spring, value: Int(progress * 100))
        case .ready:
            Image(systemName: "checkmark")
                .font(.system(size: 46, weight: .heavy))
                .foregroundStyle(Palette.lamp)
                .symbolEffect(.bounce, value: stage)
        case .failed:
            icon("exclamationmark", tint: Palette.warn)
        }
    }

    private func icon(_ name: String, tint: Color = Palette.onLamp) -> some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 76, height: 76)
            .background(
                Circle().fill(tint == Palette.onLamp ? Palette.lamp : Palette.surface)
            )
            .shadow(color: Palette.lamp.opacity(tint == Palette.onLamp ? 0.5 : 0), radius: 18)
    }
}

/// Волны, расходящиеся от центра.
private struct Pulses: View {
    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time / 2.4 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(Palette.lamp.opacity(0.5 * (1 - phase)), lineWidth: 2)
                        .scaleEffect(0.42 + phase * 0.58)
                }
            }
        }
    }
}

/// Три шага подготовки: движок, пиры, буфер.
struct StageSteps: View {
    let stage: StageOrb.Phase

    private let steps = ["Движок", "Пиры", "Буфер"]

    private var reached: Int {
        switch stage {
        case .connecting: 0
        case .searching: 1
        case .buffering: 2
        case .ready: 3
        case .failed: -1
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, name in
                let done = index < reached
                let active = index == reached
                HStack(spacing: 5) {
                    ZStack {
                        Circle()
                            .fill(done ? Palette.lamp : active ? Palette.lamp.opacity(0.25) : Palette.raised)
                            .frame(width: 18, height: 18)
                        if done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(Palette.onLamp)
                                .transition(.scale.combined(with: .opacity))
                        } else if active {
                            Circle().fill(Palette.lamp).frame(width: 7, height: 7)
                        }
                    }
                    Text(name)
                        .font(.caption.weight(active ? .bold : .medium))
                        .foregroundStyle(done || active ? .primary : Palette.tertiary)
                }
                if index < steps.count - 1 {
                    Capsule()
                        .fill(done ? Palette.lamp : Palette.raised)
                        .frame(height: 2)
                        .frame(maxWidth: 28)
                }
            }
        }
        .animation(Motion.spring, value: reached)
    }
}

/// Скорость, пиры, сиды.
struct StatsRow: View {
    let torrent: EngineTorrent?

    var body: some View {
        HStack(spacing: 0) {
            stat(speed, "МБ/с", icon: "arrow.down")
            divider
            stat(peers, "пиры", icon: "person.2.fill")
            divider
            stat("\(torrent?.connectedSeeders ?? 0)", "сиды", icon: "leaf.fill")
        }
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.06))
        }
    }

    private var speed: String {
        String(format: "%.1f", (torrent?.downloadSpeed ?? 0) / 1_048_576)
    }

    /// «подключено / известно» — видно, что пиры есть, даже если к ним
    /// ещё не подключились.
    private var peers: String {
        let active = torrent?.activePeers ?? 0
        let total = torrent?.totalPeers ?? 0
        return total > active ? "\(active)/\(total)" : "\(active)"
    }

    private var divider: some View {
        Rectangle().fill(Palette.line).frame(width: 1, height: 30)
    }

    private func stat(_ value: String, _ label: String, icon: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
                .animation(Motion.spring, value: value)
            Label(label.uppercased(), systemImage: icon)
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Palette.tertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Подсказка, когда загрузка долго стоит на месте.
///
/// Частая причина на телефоне — VPN: многие серверы режут торрент-трафик
/// или не пропускают UDP, и пиров не видно совсем.
struct StuckHint: View {
    let searching: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title3)
                .foregroundStyle(Palette.warn)
            VStack(alignment: .leading, spacing: 4) {
                Text(searching ? "Раздача не отвечает" : "Загрузка стоит")
                    .font(.subheadline.weight(.bold))
                Text("Если включён VPN, он может блокировать торренты — выключите его или добавьте Grain в исключения. Иначе попробуйте другую раздачу: у этой, возможно, нет сидов.")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warn.opacity(0.1), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Palette.warn.opacity(0.3))
        }
    }
}
