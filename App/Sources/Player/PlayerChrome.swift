import SwiftUI
import GrainPlayer

/// Материал и детали управления плеером.
///
/// Поверх видео — плотный тёмный материал, а не стекло: кнопки читаются на
/// любом кадре и не шумят его цветами. Меню — свои панели, вырастающие из
/// кнопки, а не системные списки.
enum PlayerChrome {
    /// Плотная подложка кнопок и плашек поверх видео.
    static let fill = Color(white: 0.09).opacity(0.78)
    /// Подложка панелей — плотнее: под ней текст в несколько строк.
    static let panel = Color(white: 0.1).opacity(0.96)
    /// Кромки у кнопок нет — форму даёт плотная заливка.
    static let stroke = Color.clear
    /// Выбранная строка в панели.
    static let selection = Color.white.opacity(0.14)
}

/// Время плеера: «1:05:09» или «4:12».
enum PlayerTime {
    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds).rounded(.down))
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension View {
    /// Плотная подложка поверх видео с едва заметной кромкой.
    func playerChrome<S: InsettableShape>(_ shape: S) -> some View {
        background(PlayerChrome.fill, in: shape)
            .overlay { shape.strokeBorder(PlayerChrome.stroke) }
    }
}

/// Круглая кнопка поверх видео: 44 pt, плотная подложка, отклик нажатием.
struct ChromeButton: View {
    let symbol: String
    var size: CGFloat = 44
    var active = false
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.39, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(active ? Color(white: 0.07) : .white)
                .frame(width: size, height: size)
                .background(active ? AnyShapeStyle(Color.white) : AnyShapeStyle(PlayerChrome.fill), in: .circle)
                .overlay { Circle().strokeBorder(active ? .clear : PlayerChrome.stroke) }
                .contentShape(.circle)
        }
        .buttonStyle(.pressable(scale: 0.9))
        .help(help ?? "")
        .accessibilityLabel(help ?? "")
    }
}

// MARK: - Панели

/// Какая панель открыта поверх видео.
enum PlayerPanelKind: Equatable {
    case tracks, more
}

/// Панель, вырастающая из своей кнопки: масштаб от точки кнопки, пружина
/// с перелётом. Закрывается обратно в кнопку.
struct PlayerPanel<Content: View>: View {
    /// Откуда растёт — точка кнопки в координатах панели.
    let anchor: UnitPoint
    var width: CGFloat = 300
    var maxHeight: CGFloat = 520
    @ViewBuilder let content: () -> Content

    var body: some View {
        // Короткая панель — по содержимому, длинная — прокручивается.
        ViewThatFits(in: .vertical) {
            padded
            ScrollView { padded }
                .scrollIndicators(.hidden)
                .frame(maxHeight: maxHeight)
        }
        .frame(width: width)
        .background(PlayerChrome.panel, in: .rect(cornerRadius: GRadius.xxl, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: GRadius.xxl, style: .continuous).strokeBorder(PlayerChrome.stroke)
        }
        .clipShape(.rect(cornerRadius: GRadius.xxl, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
        .environment(\.colorScheme, .dark)
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.2, anchor: anchor).combined(with: .opacity),
                removal: .scale(scale: 0.3, anchor: anchor).combined(with: .opacity)
            )
        )
    }

    private var padded: some View {
        content()
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
    }
}

/// Подпись раздела панели.
struct PanelHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.55))
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Строка выбора: выбранная — на светлой плашке, которая переезжает.
struct PanelRow: View {
    let title: String
    var detail: String? = nil
    let selected: Bool
    let pill: String
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 15, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(selected ? 1 : 0.86))
                        .lineLimit(2)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: GRadius.m + 2, style: .continuous)
                        .fill(PlayerChrome.selection)
                        .matchedGeometryEffect(id: pill, in: namespace)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Озвучка и субтитры одной панелью.
struct TracksPanel: View {
    let video: VideoPlayerModel
    let openSettings: () -> Void
    @Namespace private var pills

    var body: some View {
        VStack(spacing: 2) {
            let audio = video.audioTracks.filter { $0.id >= 0 }
            if !audio.isEmpty {
                PanelHeading(text: String(localized: "Озвучка"))
                ForEach(audio) { track in
                    PanelRow(title: track.name, selected: track.id == video.currentAudio,
                             pill: "audio", namespace: pills) {
                        withAnimation(GMotion.snappy) { video.selectAudio(track) }
                    }
                }
            }
            PanelHeading(text: String(localized: "Субтитры"))
            PanelRow(title: String(localized: "Выключены"), selected: video.currentSubtitle == nil,
                     pill: "subtitle", namespace: pills) {
                withAnimation(GMotion.snappy) { video.selectSubtitle(nil) }
            }
            ForEach(video.subtitleTracks) { track in
                PanelRow(title: track.name, selected: track.id == video.currentSubtitle,
                         pill: "subtitle", namespace: pills) {
                    withAnimation(GMotion.snappy) { video.selectSubtitle(track) }
                }
            }
            Button(action: openSettings) {
                HStack {
                    Text("Размер, задержка, громкость")
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.pressable(scale: 0.98))
            .padding(.top, 6)
        }
        .sensoryFeedback(.selection, trigger: video.currentAudio)
        .sensoryFeedback(.selection, trigger: video.currentSubtitle)
    }
}

/// Скорость, кадр и редкие действия — плитками.
struct MorePanel: View {
    let video: VideoPlayerModel
    @Binding var filled: Bool
    let lock: () -> Void
    let pictureInPicture: (() -> Void)?
    let cast: () -> Void
    @Namespace private var pills

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeading(text: String(localized: "Скорость"))
            RateRow(video: video)
                .padding(.horizontal, 6)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                tile(filled ? String(localized: "Вписать кадр") : String(localized: "Во весь экран"),
                     symbol: filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                     on: filled) { withAnimation(GMotion.snappy) { filled.toggle() } }
                tile(String(localized: "Блокировка"), symbol: "lock.fill", on: false, action: lock)
                if let pictureInPicture {
                    tile(String(localized: "В окошке"), symbol: "pip.enter", on: false, action: pictureInPicture)
                }
                tile(video.castingTo == nil ? String(localized: "На телевизор") : String(localized: "На телевизоре"),
                     symbol: video.castingTo == nil ? "tv" : "tv.inset.filled",
                     on: video.castingTo != nil, action: cast)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            .padding(.bottom, 4)
        }
    }

    private func tile(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Color(white: 0.07) : .white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(on ? Color.white : Color.white.opacity(0.08),
                        in: .rect(cornerRadius: GRadius.l + 2, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.95))
    }
}

/// Скорость — капсулой с переезжающей белой плашкой.
struct RateRow: View {
    let video: VideoPlayerModel
    @Namespace private var pills

    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.rates, id: \.self) { value in
                let selected = value == video.rate
                Button {
                    withAnimation(GMotion.snappy) { video.setRate(value) }
                } label: {
                    Text(value == 1 ? "1×" : String(format: "%g×", value))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? Color(white: 0.07) : .white.opacity(0.85))
                        .frame(maxWidth: .infinity, minHeight: GPlatform.isMac ? 34 : 40)
                        .background {
                            if selected {
                                Capsule().fill(.white).matchedGeometryEffect(id: "rate", in: pills)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.pressable(scale: 0.92))
            }
        }
        .padding(4)
        .background(.white.opacity(0.07), in: .capsule)
        .sensoryFeedback(.selection, trigger: video.rate)
    }
}

// MARK: - Перемотка

/// Полоса перемотки. В покое — 5 pt, под пальцем вырастает до 12 pt, а над
/// ней всплывает крупное время, куда попадёшь, и на сколько это от
/// текущего места.
struct PlayerScrubber: View {
    let value: Double
    let duration: Double
    /// Где фильм сейчас — для подписи «+2:15».
    let origin: Double
    let preview: ScrubPreview
    let onChange: (Double) -> Void
    let onCommit: () -> Void

    @State private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fraction = duration > 0 ? max(0, min(1, value / duration)) : 0
            let height: CGFloat = dragging ? 12 : 5
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.24))
                    .frame(height: height)
                Capsule()
                    .fill(.white)
                    .frame(width: max(height, width * fraction), height: height)
                if dragging {
                    // Кадр бывает выше надписи — всё вырастает вверх от полосы.
                    let size = bubbleWidth
                    Color.clear
                        .frame(width: size, height: 0)
                        .overlay(alignment: .bottom) { bubble.fixedSize() }
                        .offset(x: min(max(0, width * fraction - size / 2), max(0, width - size)), y: -22)
                        .transition(.opacity.combined(with: .scale(scale: 0.7, anchor: .bottom)))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging { withAnimation(GMotion.grow) { dragging = true } }
                        let x = max(0, min(width, drag.location.x))
                        let time = duration * x / max(1, width)
                        onChange(time)
                        preview.show(at: time, duration: duration)
                    }
                    .onEnded { _ in
                        withAnimation(GMotion.grow) { dragging = false }
                        preview.hide()
                        onCommit()
                    }
            )
        }
        .frame(height: 44)
        .sensoryFeedback(.impact(weight: .light), trigger: dragging)
    }

    private var bubbleWidth: CGFloat { preview.image == nil ? 100 : ScrubFrame.width }

    private var bubble: some View {
        VStack(spacing: 8) {
            if let image = preview.image {
                ScrubFrame(image: image)
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
            }
            label
        }
        .animation(GMotion.grow, value: preview.image == nil)
    }

    private var label: some View {
        VStack(spacing: 1) {
            Text(PlayerTime.format(value))
                .font(.system(size: 17, weight: .bold).monospacedDigit())
                .contentTransition(.numericText())
            let delta = value - origin
            if abs(delta) >= 1 {
                Text((delta > 0 ? "+" : "−") + PlayerTime.format(abs(delta)))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .foregroundStyle(.white)
        .frame(width: 100)
        .padding(.vertical, 7)
        .playerChrome(.rect(cornerRadius: GRadius.m + 2, style: .continuous))
    }
}

/// Кадр, на который попадёшь.
struct ScrubFrame: View {
    static let width: CGFloat = 184
    let image: CGImage

    /// Как у фильма: широкий — ниже, 4:3 — выше.
    private var height: CGFloat {
        guard image.width > 0 else { return Self.width * 9 / 16 }
        return min(138, max(76, Self.width * CGFloat(image.height) / CGFloat(image.width)))
    }

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: Self.width, height: height)
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
    }
}

// MARK: - Вход

/// Кадр подготовки, из которого вырастает плеер: тот же кадр, что был на
/// экране подготовки, держится, пока видео не пошло, и уходит в него
/// мягким наездом.
struct PlayerCurtain: View {
    let url: URL?

    var body: some View {
        ZStack {
            Color.black
            CatalogImage(url: url)
                .scaleEffect(1.08)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.45), location: 0),
                    .init(color: .black.opacity(0.15), location: 0.4),
                    .init(color: .black.opacity(0.8), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            FilmGrain().opacity(0.5)
        }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
