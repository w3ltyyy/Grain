import SwiftUI
import CoreImage.CIFilterBuiltins

/// Фон экрана подготовки: кадр фильма медленно наплывает, как в начале
/// трейлера, сверху — зерно плёнки и затемнение к тексту. Если кадра нет
/// (магнит из браузера), вместо него переливается тёмный градиент.
struct CinematicBackdrop: View {
    let url: URL?

    @State private var drift = false

    var body: some View {
        ZStack {
            Color.black

            if url != nil {
                CatalogImage(url: url)
                    .scaleEffect(drift ? 1.14 : 1.02)
                    .offset(x: drift ? -14 : 10, y: drift ? -8 : 6)
            } else {
                Aurora()
            }

            // Тёмные края: текст внизу читается на любом кадре.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .clear, location: 0.25),
                    .init(color: .black.opacity(0.35), location: 0.5),
                    .init(color: .black.opacity(0.92), location: 0.82),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [.clear, .black.opacity(0.55)],
                center: .center, startRadius: 120, endRadius: 520
            )

            FilmGrain()
                .opacity(0.5)
        }
        .clipped()
        .ignoresSafeArea()
        .looping($drift, .easeInOut(duration: 22).repeatForever(autoreverses: true))
    }
}

/// Переливающийся градиент в тонах акцента.
private struct Aurora: View {
    @Environment(\.tabIsActive) private var active

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let x = Float(0.5 + 0.25 * sin(t * 0.35))
            let y = Float(0.5 + 0.2 * cos(t * 0.28))
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [x, y], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    .black, Palette.accent.opacity(0.18), .black,
                    Palette.accent.opacity(0.1), Palette.accent.opacity(0.75), Palette.accent.opacity(0.14),
                    .black, Palette.accent.opacity(0.15), .black,
                ]
            )
        }
    }
}

/// Зерно плёнки: одна текстура шума, которая двадцать четыре раза в
/// секунду сдвигается случайно — как зерно, которое не стоит на месте.
struct FilmGrain: View {
    @Environment(\.tabIsActive) private var active

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !active)) { context in
            let seed = context.date.timeIntervalSinceReferenceDate
            let dx = CGFloat((seed * 7919).truncatingRemainder(dividingBy: 1)) * 160
            let dy = CGFloat((seed * 104_729).truncatingRemainder(dividingBy: 1)) * 160
            GeometryReader { proxy in
                if let noise = GrainTexture.image {
                    Image(decorative: noise, scale: 2)
                        .resizable(resizingMode: .tile)
                        .frame(width: proxy.size.width + 200, height: proxy.size.height + 200)
                        .offset(x: -dx, y: -dy)
                }
            }
        }
        .blendMode(.overlay)
        .allowsHitTesting(false)
        .clipped()
    }
}

/// Текстура шума, посчитанная один раз на всё приложение.
private enum GrainTexture {
    static let image: CGImage? = {
        let random = CIFilter.randomGenerator()
        let mono = CIFilter.colorControls()
        mono.inputImage = random.outputImage
        mono.saturation = 0
        mono.contrast = 1.4
        guard let output = mono.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 160, height: 160)),
              let cg = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return cg
    }()
}

/// Тонкий луч прогресса. Пока процентов нет, по нему бежит блик — как
/// свет проектора, который ещё не навели на экран.
struct ProgressBeam: View {
    let progress: Double
    let isIndeterminate: Bool
    var failed = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))

                if isIndeterminate {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let phase = (t / 1.6).truncatingRemainder(dividingBy: 1)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [.clear, Palette.accent, .clear],
                                    startPoint: .leading, endPoint: .trailing
                                )
                            )
                            .frame(width: width * 0.35)
                            .offset(x: (width * 1.35) * phase - width * 0.35)
                            .shadow(color: Palette.accent.opacity(0.8), radius: 6)
                    }
                    .clipShape(.capsule)
                    .transition(.opacity)
                } else {
                    Capsule()
                        .fill(failed ? Palette.warn : Palette.accent)
                        .frame(width: max(3, width * max(0, min(1, progress))))
                        .shadow(color: (failed ? Palette.warn : Palette.accent).opacity(0.9), radius: 8)
                        .animation(.easeOut(duration: 0.5), value: progress)
                        .transition(.opacity)
                }
            }
        }
        .animation(Motion.spring, value: isIndeterminate)
    }
}

/// Метка на стекле: серия, перевод, качество.
struct MetaChip: View {
    let icon: String
    let text: String
    var accent = false

    var body: some View {
        Label {
            Text(text).lineLimit(1)
        } icon: {
            Image(systemName: icon).font(.caption2.weight(.bold))
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(accent ? Palette.onAccent : .white.opacity(0.9))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            if accent {
                Capsule().fill(Palette.accentGradient)
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
        }
        .overlay { Capsule().strokeBorder(.white.opacity(accent ? 0 : 0.1)) }
        .environment(\.colorScheme, .dark)
    }
}

/// Этапы подготовки: движок, раздача, буфер. Пройденные — с галочкой,
/// текущий пульсирует.
struct StageSteps: View {
    /// 0 — движок, 1 — раздача, 2 — буфер, 3 — всё готово.
    let current: Int
    var failed = false

    private let titles = ["Движок", "Раздача", "Буфер"]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(titles.indices, id: \.self) { index in
                step(index)
                if index < titles.count - 1 {
                    Capsule()
                        .fill(index < current ? Palette.accent.opacity(0.8) : .white.opacity(0.15))
                        .frame(height: 2)
                        .frame(maxWidth: 28)
                }
            }
        }
        .animation(Motion.spring, value: current)
    }

    private func step(_ index: Int) -> some View {
        let done = index < current
        let active = index == current
        return HStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(done ? AnyShapeStyle(Palette.accentGradient)
                          : AnyShapeStyle(active ? (failed ? Palette.warn.opacity(0.3) : Palette.accent.opacity(0.25)) : .white.opacity(0.1)))
                    .frame(width: 16, height: 16)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(Palette.onAccent)
                } else if active {
                    // Системный пульс меняет только прозрачность: повторяющаяся
                    // анимация подхватывала сдвиги раскладки, и точка уезжала.
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(failed ? Palette.warn : Palette.accent)
                        .symbolEffect(.pulse, options: .repeating, isActive: !failed)
                }
            }
            Text(titles[index])
                .font(.caption.weight(active ? .bold : .medium))
                .foregroundStyle(active ? .white : .white.opacity(done ? 0.75 : 0.4))
        }
    }
}

/// Живая сводка раздачи: скорость с графиком, пиры, сиды и источник.
struct LiveStatsCard: View {
    let speed: Double
    let samples: [Double]
    let peers: Int
    let seeders: Int
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("СКОРОСТЬ")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.45))
                    Text(Self.speedLabel(speed))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                }
                SpeedSparkline(samples: samples)
                    .frame(height: 30)
                    .frame(maxWidth: .infinity)
                stat("Пиры", peers)
                stat("Сиды", seeders)
            }
            Text(source)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.08))
        }
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.4), value: speed)
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .heavy))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.45))
            Text("\(value)")
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        }
    }

    static func speedLabel(_ bytes: Double) -> String {
        let mb = bytes / 1_048_576
        if mb >= 10 { return String(format: "%.0f МБ/с", mb) }
        if mb >= 0.1 { return String(format: "%.1f МБ/с", mb) }
        return String(format: "%.0f КБ/с", bytes / 1024)
    }
}

/// График скорости за последние секунды: линия акцента и мягкая заливка.
struct SpeedSparkline: View {
    let samples: [Double]

    var body: some View {
        GeometryReader { proxy in
            let points = Self.points(samples, in: proxy.size)
            if points.count > 1 {
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Palette.accent.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .shadow(color: Palette.accent.opacity(0.7), radius: 4)
                }
            } else {
                Capsule().fill(.white.opacity(0.08)).frame(height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private static func points(_ samples: [Double], in size: CGSize) -> [CGPoint] {
        guard samples.count > 1 else { return [] }
        let top = max(samples.max() ?? 1, 64 * 1024)
        let step = size.width / CGFloat(samples.count - 1)
        return samples.enumerated().map { index, value in
            CGPoint(x: CGFloat(index) * step, y: size.height - CGFloat(value / top) * (size.height - 2) - 1)
        }
    }
}
