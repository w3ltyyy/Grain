import SwiftUI
import GrainMetadata
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Цвет фильма

/// Основной цвет кадра — для кнопки «Смотреть» (DESIGN.md: единственное
/// цветное место интерфейса, и у каждого фильма своё).
///
/// Кадр сжимается до 24×24, у каждой точки берётся оттенок с весом по
/// насыщенности и средней яркости: тёмные провалы и пересвеченное небо не
/// голосуют. Результат приглушается до пастели с тёмным текстом — на
/// тёмной шапке он читается всегда. Чёрно-белое кино цвета не даёт.
@MainActor
enum FilmColor {
    private static var cache: [URL: Color] = [:]
    private static var misses: Set<URL> = []

    static func cached(_ url: URL?) -> Color? { url.flatMap { cache[$0] } }

    static func of(_ url: URL?) async -> Color? {
        guard let url else { return nil }
        if let hit = cache[url] { return hit }
        if misses.contains(url) { return nil }
        guard let image = await RemoteImage.image(for: url), let cg = image.grainCGImage else { return nil }
        let color = await Task.detached(priority: .utility) { dominant(cg) }.value
        if let color { cache[url] = color } else { misses.insert(url) }
        return color
    }

    nonisolated private static func dominant(_ image: CGImage) -> Color? {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        var x = 0.0, y = 0.0, weightSum = 0.0, saturationSum = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[index]) / 255, g = Double(pixels[index + 1]) / 255, b = Double(pixels[index + 2]) / 255
            let maxC = max(r, g, b), minC = min(r, g, b)
            let brightness = maxC
            let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
            guard brightness > 0.16, saturation > 0.12 else { continue }
            var hue: Double
            let delta = maxC - minC
            if delta == 0 { continue }
            if maxC == r { hue = (g - b) / delta } else if maxC == g { hue = 2 + (b - r) / delta } else { hue = 4 + (r - g) / delta }
            hue = (hue / 6).truncatingRemainder(dividingBy: 1)
            if hue < 0 { hue += 1 }
            let weight = saturation * (1 - abs(brightness - 0.6))
            x += cos(hue * 2 * .pi) * weight
            y += sin(hue * 2 * .pi) * weight
            weightSum += weight
            saturationSum += saturation * weight
        }
        // Почти серый кадр — цвета нет, кнопка останется светлой.
        guard weightSum > 18 else { return nil }
        var hue = atan2(y, x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let saturation = min(0.42, max(0.2, saturationSum / weightSum * 0.75))
        return Color(hue: hue, saturation: saturation, brightness: 0.9)
    }
}

private extension PlatformImage {
    var grainCGImage: CGImage? {
        #if canImport(UIKit)
        cgImage
        #else
        cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }
}

/// Кнопка «Смотреть» цвета фильма. Нет цвета — светлая, как раньше.
struct FilmButtonStyle: ButtonStyle {
    let tint: Color?
    var height: CGFloat = GPlatform.isMac ? 44 : 50
    /// Нажимать пока нечего: спокойный графит вместо мутного цвета фильма.
    var isDimmed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isDimmed ? GColor.textSecondary : Color(white: 0.07))
            .padding(.horizontal, 22)
            .frame(minHeight: height)
            .background(isDimmed ? GColor.raised : tint ?? Color(white: 0.96), in: .capsule)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(configuration.isPressed ? GMotion.pressDown : GMotion.pressUp, value: configuration.isPressed)
            .animation(GMotion.cinematic, value: tint)
            .animation(GMotion.snappy, value: isDimmed)
            #if os(iOS)
            .sensoryFeedback(trigger: configuration.isPressed) { _, pressed in
                pressed ? .impact(weight: .medium, intensity: 0.8) : nil
            }
            #endif
    }
}

// MARK: - Заблокированная кнопка

/// Фильм не вышел или раздач нет — вместо «Смотреть» кнопка с замком.
/// Нажать её нельзя; рядом колокольчик «Сообщить».
struct LockedWatchButton: View {
    let title: String
    @State private var nudge = 0

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 15, weight: .semibold))
                .symbolEffect(.bounce, value: nudge)
            Text(title)
                .font(.system(size: GPlatform.isMac ? 15 : 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 22)
        .frame(minHeight: GPlatform.isMac ? 44 : 50)
        .frame(maxWidth: GPlatform.isMac ? nil : .infinity)
        .background(.white.opacity(0.12), in: .capsule)
        .contentShape(.capsule)
        // Тап по замку — короткий кивок замка, а не тишина.
        .onTapGesture { nudge += 1 }
        .sensoryFeedback(.warning, trigger: nudge)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

// MARK: - Факты

/// Крупные цифры в строку: бюджет, сборы, окупаемость — или сезоны, серии,
/// статус сериала. Без карточек и линий: число и подпись под ним.
struct FactsStrip: View {
    struct Fact: Identifiable {
        let value: String
        let label: String
        var id: String { label }
    }

    let facts: [Fact]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: GPlatform.isMac ? 44 : 28) { cells }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: GSpace.l) { cells }
        }
    }

    private var cells: some View {
        ForEach(facts) { fact in
            VStack(alignment: .leading, spacing: 3) {
                Text(fact.value)
                    .font(.system(size: GPlatform.isMac ? 30 : 26, weight: .semibold).monospacedDigit())
                    .tracking(-0.6)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(fact.label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    static func money(_ dollars: Int) -> String {
        let value = Double(dollars)
        if value >= 1_000_000_000 {
            return "$" + (value / 1_000_000_000).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.locale)) + String(localized: " млрд")
        }
        if value >= 1_000_000 { return String(localized: "$\(Int((value / 1_000_000).rounded())) млн") }
        return String(localized: "$\(Int((value / 1000).rounded())) тыс.")
    }

    static func movieFacts(_ movie: MovieDetails) -> [Fact] {
        var facts: [Fact] = []
        if let budget = movie.budget { facts.append(Fact(value: money(budget), label: String(localized: "бюджет"))) }
        if let revenue = movie.revenue { facts.append(Fact(value: money(revenue), label: String(localized: "собрал в прокате"))) }
        if let multiple = movie.returnMultiple {
            let text = multiple >= 1
                ? "×" + (multiple).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.locale))
                : "\(Int((multiple * 100).rounded()))%"
            facts.append(Fact(value: text, label: multiple >= 1 ? String(localized: "окупился") : String(localized: "вернул бюджета")))
        }
        return facts
    }

    static func showFacts(_ show: ShowDetails) -> [Fact] {
        var facts: [Fact] = []
        let seasons = show.regularSeasons.count
        if seasons > 0 { facts.append(Fact(value: "\(seasons)", label: Plural.form(seasons, "сезон", "сезона", "сезонов"))) }
        if let episodes = show.numberOfEpisodes, episodes > 0 {
            facts.append(Fact(value: "\(episodes)", label: Plural.form(episodes, "серия", "серии", "серий")))
        }
        if show.isOngoing {
            if let next = show.nextEpisode, let date = next.airDate.flatMap(ReleaseDate.parse) {
                facts.append(Fact(value: ReleaseDate.short(date), label: String(localized: "новая серия")))
            } else {
                facts.append(Fact(value: String(localized: "Идёт"), label: String(localized: "сериал выходит")))
            }
        } else if show.status == "Ended" || show.status == "Canceled" {
            facts.append(Fact(value: show.status == "Canceled" ? String(localized: "Закрыт") : String(localized: "Завершён"), label: String(localized: "сериал")))
        }
        return facts
    }
}

/// Даты выхода TMDB — «2026-03-12».
enum ReleaseDate {
    static func parse(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }

    /// «12 марта», «12 марта 2027» — год, только если не текущий.
    static func short(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.locale
        // Ближайшие ~11 месяцев год очевиден («28 января» — следующего), дальше
        // нужен год, и месяц сокращается, чтобы влезть в кнопку.
        let soon = date.timeIntervalSinceNow < 330 * 86_400
        formatter.dateFormat = soon ? "d MMMM" : "d MMM yyyy"
        return formatter.string(from: date)
    }

    static func isFuture(_ text: String?) -> Bool {
        guard let date = text.flatMap(parse) else { return false }
        return date > Calendar.current.startOfDay(for: Date())
    }
}

// MARK: - Кадры и трейлеры

/// Полка «Кадры и трейлеры»: сначала трейлеры (на кадре фильма — превью с
/// YouTube из России часто не грузятся), потом кадры. Кадр раскрывается на
/// весь экран прямо из своей плитки.
struct StillsShelf: View {
    let trailers: [Trailer]
    let stills: [String]
    let images: TMDBImages
    let namespace: Namespace.ID
    let openedStill: String?
    let playTrailer: (Trailer) -> Void
    let openStill: (String) -> Void

    private var tileWidth: CGFloat { GPlatform.isMac ? 300 : 230 }

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "Кадры и трейлеры"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: GSpace.m) {
                    ForEach(Array(trailers.prefix(3).enumerated()), id: \.element.id) { index, trailer in
                        Button { playTrailer(trailer) } label: {
                            tile(stills.isEmpty ? nil : stills[(stills.count - 1 - index % stills.count)]) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Spacer()
                                    HStack(spacing: 6) {
                                        Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                                        Text("Трейлер").font(.system(size: 13, weight: .semibold))
                                    }
                                    Text(trailer.name)
                                        .font(.gCaption)
                                        .foregroundStyle(.white.opacity(0.75))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(GSpace.m)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                .background {
                                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                                }
                            }
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                        .accessibilityLabel("Трейлер: \(trailer.name)")
                    }
                    ForEach(stills, id: \.self) { path in
                        Button { openStill(path) } label: {
                            tile(path) { Color.clear }
                                .matchedGeometryEffect(id: path, in: namespace, isSource: openedStill != path)
                                .opacity(openedStill == path ? 0 : 1)
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                        .accessibilityLabel("Кадр из фильма")
                    }
                }
                .padding(.horizontal, GSpace.gutter)
            }
            .horizontalScrollRegion()
            .scrollClipDisabled()
            .padding(.horizontal, -GSpace.gutter)
        }
    }

    private func tile<Overlay: View>(_ path: String?, @ViewBuilder overlay: () -> Overlay) -> some View {
        CatalogImage(url: images.url(path, .backdrop))
            .frame(width: tileWidth, height: tileWidth * 9 / 16)
            .overlay { overlay() }
            .clipShape(.rect(cornerRadius: GRadius.l, style: .continuous))
            .hoverLift(1.02)
    }
}

/// Кадр на весь экран: вырастает из плитки, листается вбок, закрывается
/// крестиком, щелчком мимо, Esc или смахиванием вниз.
struct StillViewer: View {
    let stills: [String]
    /// Плитка, из которой кадр вырос и в которую сядет при закрытии.
    @Binding var anchor: String?
    /// Кадр на экране — листается, привязка к плитке при этом не прыгает.
    @Binding var current: String?
    let images: TMDBImages
    let namespace: Namespace.ID
    @State private var drag: CGSize = .zero
    @State private var chromeShown = false

    var body: some View {
        if let path = current {
            ZStack {
                Color.black
                    .opacity(0.94 * (1 - min(1, abs(drag.height) / 400)))
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)

                CatalogImage(url: images.url(path, .backdropLarge), contentMode: .fit)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: abs(drag.height) > 0 ? GRadius.l : 0, style: .continuous))
                    .matchedGeometryEffect(id: anchor ?? path, in: namespace)
                    .offset(drag)
                    .scaleEffect(1 - min(0.15, abs(drag.height) / 1600))
                    .padding(.horizontal, GPlatform.isMac ? 60 : 0)
                    .gesture(dragGesture)
                    .onTapGesture { withAnimation(GMotion.fade) { chromeShown.toggle() } }

                chrome(path)
                    .opacity(chromeShown && drag == .zero ? 1 : 0)
            }
            .onAppear {
                withAnimation(GMotion.fade.delay(0.25)) { chromeShown = true }
            }
            #if os(macOS)
            .onKeyPress(.leftArrow) { step(-1); return .handled }
            .onKeyPress(.rightArrow) { step(1); return .handled }
            .onKeyPress(.escape) { close(); return .handled }
            .focusable()
            .focusEffectDisabled()
            #endif
        }
    }

    private func chrome(_ path: String) -> some View {
        VStack {
            HStack {
                Text("\((stills.firstIndex(of: path) ?? 0) + 1) из \(stills.count)")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .contentTransition(.numericText())
                Spacer()
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.white.opacity(0.14), in: .circle)
                }
                .buttonStyle(.pressable(scale: 0.9))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, GSpace.xl)
            .padding(.top, GPlatform.isMac ? GSpace.xl : 56)
            Spacer()
            // На iPhone листают пальцем — стрелки только на Mac.
            if GPlatform.isMac {
                HStack(spacing: GSpace.l) {
                    arrow("chevron.left", disabled: stills.first == path) { step(-1) }
                    arrow("chevron.right", disabled: stills.last == path) { step(1) }
                }
                .padding(.bottom, 100)
            }
        }
    }

    private func arrow(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.14), in: .circle)
        }
        .buttonStyle(.pressable(scale: 0.9))
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
    }

    /// Вбок — листать, вниз или вверх — закрыть: кадр идёт за пальцем.
    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                if abs(value.translation.height) > abs(value.translation.width) {
                    drag = CGSize(width: 0, height: value.translation.height)
                } else {
                    drag = CGSize(width: value.translation.width * 0.6, height: 0)
                }
            }
            .onEnded { value in
                if abs(value.translation.height) > 140 {
                    close()
                } else if value.translation.width < -80 {
                    withAnimation(GMotion.snappy) { drag = .zero }
                    step(1)
                } else if value.translation.width > 80 {
                    withAnimation(GMotion.snappy) { drag = .zero }
                    step(-1)
                } else {
                    withAnimation(GMotion.pressUp) { drag = .zero }
                }
            }
    }

    private func step(_ delta: Int) {
        guard let path = current, let index = stills.firstIndex(of: path) else { return }
        let next = index + delta
        guard stills.indices.contains(next) else { return }
        withAnimation(GMotion.snappy) { current = stills[next] }
    }

    private func close() {
        chromeShown = false
        // Садится в плитку того кадра, что сейчас на экране.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { anchor = current }
        withAnimation(GMotion.grow) {
            current = nil
            anchor = nil
            drag = .zero
        }
    }
}

// MARK: - Кнопки рядом со «Смотреть»

/// Второстепенные действия одной капсулой: «Буду смотреть», трейлер,
/// «Поделиться». Не три отдельных квадрата со стеклом, а одна плотная
/// деталь той же высоты, что «Смотреть», — кнопка цвета фильма остаётся
/// главной, а остальное собрано рядом.
struct ActionCluster<Content: View>: View {
    var height: CGFloat = GPlatform.isMac ? 44 : 50
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, 3)
            .frame(height: height)
            .background(.white.opacity(0.14), in: .capsule)
            .environment(\.clusterHeight, height)
    }
}

private struct ClusterHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 50
}

extension EnvironmentValues {
    var clusterHeight: CGFloat {
        get { self[ClusterHeightKey.self] }
        set { self[ClusterHeightKey.self] = newValue }
    }
}

/// Значок внутри капсулы: круг под пальцем и курсором, включённый — белый
/// круг с тёмным значком.
struct ClusterIconStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        ClusterIconLabel(configuration: configuration, isOn: isOn)
    }
}

private struct ClusterIconLabel: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    @State private var hovering = false
    @Environment(\.clusterHeight) private var height
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let side = height - 6
        configuration.label
            .font(.system(size: GPlatform.isMac ? 16 : 18, weight: .semibold))
            .foregroundStyle(isOn ? Color(white: 0.07) : .white)
            .frame(width: side + 4, height: side)
            .background {
                Circle()
                    .fill(isOn ? .white : .white.opacity(configuration.isPressed ? 0.2 : hovering ? 0.12 : 0))
                    .frame(width: side, height: side)
            }
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(configuration.isPressed ? GMotion.pressDown : GMotion.pressUp, value: configuration.isPressed)
            .animation(GMotion.grow, value: isOn)
            .animation(GMotion.fade, value: hovering)
            .onHover { hovering = $0 && isEnabled }
            #if os(iOS)
            .sensoryFeedback(.impact(weight: .light), trigger: isOn)
            #endif
    }
}

// MARK: - Оценки

/// Оценки крупными цифрами с подписью площадки — как строка в титрах, без
/// рамок и цветных значков.
struct RatingsRow: View {
    struct Score: Identifiable {
        let source: String
        let value: Double
        var id: String { source }
    }

    let scores: [Score]

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ForEach(Array(scores.enumerated()), id: \.element.id) { index, score in
                if index > 0 {
                    Rectangle()
                        .fill(.white.opacity(0.22))
                        .frame(width: 1, height: 26)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.format(score.value))
                        .font(.system(size: GPlatform.isMac ? 24 : 22, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(value: score.value))
                    Text(score.source)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(score.source): \(Self.format(score.value))")
            }
        }
    }

    /// «8,7» — с запятой, по-русски.
    static func format(_ value: Double) -> String {
        (value).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.locale))
    }
}
