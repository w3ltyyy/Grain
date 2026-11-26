import SwiftUI
import GrainMetadata
import GrainLibrary

/// Витрина вверху главной — как в Apple TV.
///
/// Кадр на всю ширину медленно наплывает (эффект Кена Бёрнса), следующий
/// проявляется поверх него, а не уезжает вбок. Вместо названия — логотип
/// фильма из TMDB, если он есть. Внизу — полоски, как в сторис: видно,
/// сколько кадров в витрине и когда сменится этот. На iPhone кадры
/// листаются свайпом, на Mac — стрелками у краёв и миниатюрами справа.
struct HomeShowcase: View {
    let items: [MediaSummary]
    let images: TMDBImages
    let zoom: Namespace.ID
    /// Высота строки состояния: кадр заходит под неё, а подпись — нет.
    let topInset: CGFloat

    @Environment(AppModel.self) private var model
    @Environment(\.tabIsActive) private var tabIsActive
    #if os(macOS)
    /// Окно активно. Работаете в другом приложении — витрина стоит.
    @Environment(\.appearsActive) private var windowActive
    #endif
    /// Витрина в кадре ленты, а не прокручена за край.
    @State private var onScreen = true
    /// Тема страницы: сама витрина всегда тёмная, но книзу должна
    /// переходить в фон страницы — в светлой теме он белый.
    @Environment(\.colorScheme) private var pageScheme
    @AppStorage("heroTrailers") private var heroTrailers = true

    @State private var index = 0
    /// Когда показан текущий кадр — от этого считается полоска.
    @State private var shownAt = Date()
    @State private var logos: [String: URL] = [:]
    @State private var appeared = false
    @State private var hovering = false
    /// Направление последней смены — подпись въезжает с той стороны.
    @State private var forward = true
    @State private var drag: CGFloat = 0
    /// Смены кадра руками. Отклик — только на них: смена по таймеру
    /// вибрировала и под открытым плеером.
    @State private var userSteps = 0

    /// Трейлер текущего кадра: ключ YouTube и пошло ли видео на самом деле.
    @State private var trailer: (itemID: Int, key: String)?
    @State private var trailerPlaying = false

    #if os(iOS)
    private let height: CGFloat = 580
    private let logoSize = CGSize(width: 260, height: 96)
    private let titleSize: CGFloat = 34
    private let captionWidth: CGFloat = .infinity
    private let inset: CGFloat = GSpace.gutter + 4
    #else
    private let height: CGFloat = 640
    private let logoSize = CGSize(width: 420, height: 140)
    private let titleSize: CGFloat = 54
    private let captionWidth: CGFloat = 560
    private let inset: CGFloat = 48
    #endif

    /// Витрина на экране: показана, её вкладка открыта, лента не
    /// прокручена мимо, а на Mac ещё и окно активно. Раньше прокрученная
    /// за край витрина продолжала считать кадры и играть трейлер: Grain
    /// держал треть ядра, а WindowServer — ещё столько же.
    private var visible: Bool {
        #if os(macOS)
        appeared && tabIsActive && onScreen && windowActive
        #else
        appeared && tabIsActive && onScreen
        #endif
    }

    /// Сколько держится кадр. С трейлером — дольше: его стоит досмотреть.
    private var dwell: TimeInterval { trailerPlaying ? 34 : 8 }

    private var current: MediaSummary { items[min(index, items.count - 1)] }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            backdrop
            scrim
            caption
                .padding(.horizontal, inset)
                .padding(.bottom, GPlatform.isMac ? 56 : 30)
            #if os(macOS)
            arrows
            #endif
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .contentShape(.rect)
        .environment(\.colorScheme, .dark)
        #if os(iOS)
        .overlay(alignment: .topLeading) { wordmark }
        .gesture(swipe)
        .visualEffect { content, proxy in
            // Оттягивание ленты вниз: кадр растёт вверх от нижнего края.
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            return content.scaleEffect(1 + pull / 560, anchor: .bottom)
        }
        #else
        .onHover { hovering = $0 }
        // Двумя пальцами по трекпаду — листать кадры, как фото.
        .trackpadSwipe(enabled: visible) { forward in step(forward ? 1 : -1) }
        #endif
        .sensoryFeedback(.selection, trigger: userSteps)
        .onAppear {
            appeared = true
            shownAt = Date()
        }
        .onDisappear { appeared = false }
        .onScrollVisibilityChange(threshold: 0.15) { onScreen = $0 }
        .onChange(of: visible) { _, now in
            if now { shownAt = Date() }
        }
        .task { await prefetch() }
        .task { await autoAdvance() }
        .task(id: TrailerSlot(item: current.id, visible: visible)) { await loadTrailer() }
    }

    // MARK: - Кадр

    private var backdrop: some View {
        ZStack {
            Color.black
            ShowcaseFrame(
                url: images.url(current.backdropPath, .backdropLarge),
                anchor: Self.anchors[index % Self.anchors.count]
            )
            .id(current.id)
            .transition(.opacity)
            .overlay { trailerLayer }
        }
        .animation(.easeInOut(duration: 1.1), value: current.id)
        .offset(x: drag * 0.25)
    }

    /// Беззвучный трейлер поверх кадра. Невидим, пока YouTube не сообщит,
    /// что видео пошло: недоступный YouTube не должен заменить кадр
    /// чёрным прямоугольником.
    @ViewBuilder
    private var trailerLayer: some View {
        if let trailer, trailer.itemID == current.id {
            GeometryReader { proxy in
                YouTubePlayer(key: trailer.key, muted: true, controls: false) {
                    // YouTube первые секунды держит поверх видео свои кнопки
                    // и заголовок — показываем, когда уберёт.
                    Task {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation(.easeIn(duration: 1.2)) { trailerPlaying = true }
                        shownAt = Date()
                    }
                }
                .frame(width: max(proxy.size.width, proxy.size.height * 16 / 9),
                       height: max(proxy.size.height, proxy.size.width * 9 / 16))
                // Чуть крупнее кадра: подписи YouTube по краям уходят за обрез.
                .scaleEffect(1.22)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .opacity(trailerPlaying ? 1 : 0)
            .allowsHitTesting(false)
        }
    }

    /// Затемнения: сверху — под строку состояния и панель окна, снизу —
    /// переход в фон ленты, слева на Mac — под подпись.
    private var scrim: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .clear, location: 0.2),
                    .init(color: .clear, location: 0.36),
                    .init(color: .black.opacity(0.55), location: 0.62),
                    .init(color: .black.opacity(0.9), location: 0.86),
                    // Под подписью кадр тёмный в любой теме, и только ниже
                    // полосок плавно переходит в фон страницы.
                    .init(color: .black, location: GPlatform.isMac ? 0.93 : 0.955),
                    .init(color: pageScheme == .light ? .white : .black, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            if GPlatform.isMac {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.7), location: 0),
                        .init(color: .black.opacity(0.25), location: 0.45),
                        .init(color: .clear, location: 0.7),
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            }
        }
        .allowsHitTesting(false)
    }

    /// Точки, к которым кадр наплывает, — по очереди, чтобы движение не
    /// повторялось.
    private static let anchors: [UnitPoint] = [.topLeading, .bottomTrailing, .center, .topTrailing, .bottomLeading]

    // MARK: - Подпись

    private var caption: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            VStack(alignment: .leading, spacing: GSpace.m) {
                Text(eyebrow(current))
                    .gEyebrowStyle(.white.opacity(0.72))
                title(current)
                meta(current)
                if !current.overview.isEmpty {
                    Text(current.overview)
                        .font(GPlatform.isMac ? .system(size: 14.5) : .system(size: 14))
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .id(current.id)
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(x: forward ? 24 : -24)),
                removal: .opacity
            ))
            actions(current)
                .padding(.top, GSpace.xs)
            segments
                .padding(.top, GSpace.s)
        }
        .frame(maxWidth: captionWidth, alignment: .leading)
        .animation(GMotion.gentle, value: current.id)
    }

    private func eyebrow(_ item: MediaSummary) -> String {
        let kind = item.kind == .movie ? String(localized: "Фильм") : String(localized: "Сериал")
        // Под возрастным порогом это подборка, а не тренды.
        if model.isChild { return kind }
        return String(localized: "\(kind) · №\(index + 1) в трендах недели")
    }

    /// Логотип, а если его нет — название крупно.
    @ViewBuilder
    private func title(_ item: MediaSummary) -> some View {
        if let logo = logos[key(item)] {
            LogoImage(url: logo, fallback: item.title, size: logoSize, titleSize: titleSize)
        } else {
            titleText(item.title)
        }
    }

    private func titleText(_ title: String) -> some View {
        Text(title)
            .font(.system(size: titleSize, weight: .bold))
            .tracking(-0.8)
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    private func meta(_ item: MediaSummary) -> some View {
        HStack(spacing: 7) {
            if item.voteAverage > 0 {
                GRatingLabel(item.voteAverage)
                    .foregroundStyle(item.voteAverage >= 7.5 ? GColor.positive : .white)
                dot
            }
            if let year = item.year {
                Text(String(year))
                dot
            }
            let genres = item.genreIDs.compactMap(GenreNames.label).prefix(2)
            if !genres.isEmpty {
                Text(genres.joined(separator: ", "))
            }
        }
        .font(.system(size: 13.5, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.88))
        .lineLimit(1)
    }

    private var dot: some View {
        Circle().fill(.white.opacity(0.45)).frame(width: 3, height: 3)
    }

    private func actions(_ item: MediaSummary) -> some View {
        let source = "showcase-\(item.kind.rawValue)-\(item.id)"
        let saved = model.isInWatchlist(item)
        // На iPhone кнопки скромнее: три крупные заняли бы всю ширину.
        let size: GButton.Size = GPlatform.isMac ? .large : .medium
        return HStack(spacing: GSpace.s) {
            // У фильма «Смотреть» сразу ведёт к выбору перевода, у сериала —
            // в карточку, к сериям.
            NavigationLink(value: Route.title(
                item,
                autoplay: item.kind == .movie ? EpisodeTarget(season: 0, episode: 0) : nil,
                zoom: source
            )) {
                GButtonLabel(title: String(localized: "Смотреть"), symbol: "play.fill", size: size)
            }
            .buttonStyle(GButtonStyle(variant: .primary, size: size))
            .matchedTransitionSource(id: source, in: zoom)
            NavigationLink(value: Route.title(item)) {
                GButtonLabel(title: String(localized: "Подробнее"), symbol: nil, size: size)
            }
            .buttonStyle(GButtonStyle(variant: .glass, size: size))
            GIconButton(saved ? "checkmark" : "plus", variant: .glass, size: size,
                        help: saved ? String(localized: "Убрать из «Буду смотреть»") : String(localized: "Буду смотреть")) {
                withAnimation(GMotion.spring) { _ = model.toggleWatchlist(item) }
            }
            .contentTransition(.symbolEffect(.replace))
        }
    }

    // MARK: - Полоски

    /// Полоски кадров: прошлые залиты, текущая наполняется, будущие пусты.
    /// Нажатие — к этому кадру.
    @ViewBuilder
    private var segments: some View {
        // Скрытая витрина — без часов вовсе: часы на паузе всё равно
        // пересобирали полоски, и невидимая главная грела процессор.
        segmentBar
    }

    private var segmentBar: some View {
            HStack(spacing: 5) {
                ForEach(items.indices, id: \.self) { position in
                    Button { go(to: position) } label: {
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.24))
                            if position < index {
                                Capsule().fill(.white)
                            } else if position == index {
                                currentFill
                            }
                        }
                        .frame(width: position == index ? 34 : 18, height: 4)
                        .padding(.vertical, 8)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Кадр \(position + 1) из \(items.count)")
                }
            }
            .animation(GMotion.spring, value: index)
    }

    /// Наполнение текущей полоски. Часы — только у неё: раньше они каждый
    /// кадр пересобирали весь ряд полосок.
    @ViewBuilder
    private var currentFill: some View {
        if visible {
            TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                let fraction = min(1, max(0, context.date.timeIntervalSince(shownAt) / dwell))
                Capsule().fill(.white)
                    .scaleEffect(x: fraction, anchor: .leading)
            }
        } else {
            Capsule().fill(.white).scaleEffect(x: 0.001, anchor: .leading)
        }
    }

    // MARK: - Mac

    #if os(macOS)
    /// Стрелки у краёв — появляются под курсором.
    private var arrows: some View {
        HStack {
            GIconButton("chevron.left", variant: .glass, help: String(localized: "Предыдущий")) { step(-1) }
            Spacer()
            GIconButton("chevron.right", variant: .glass, help: String(localized: "Следующий")) { step(1) }
        }
        .padding(.horizontal, GSpace.l)
        .frame(maxHeight: .infinity)
        .padding(.bottom, 40)
        .opacity(hovering ? 1 : 0)
        .animation(GMotion.fade, value: hovering)
    }
    #endif

    // MARK: - iPhone

    #if os(iOS)
    private var wordmark: some View {
        Text("Grain")
            .font(.system(size: 26, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 8)
            .padding(.leading, inset)
            .padding(.top, topInset + 4)
            .allowsHitTesting(false)
    }

    /// Свайп вбок меняет кадр; вертикальный ход отдаётся ленте.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                drag = value.translation.width
            }
            .onEnded { value in
                let width = value.translation.width
                withAnimation(GMotion.spring) { drag = 0 }
                guard abs(width) > abs(value.translation.height), abs(width) > 60 else { return }
                step(width < 0 ? 1 : -1)
            }
    }
    #endif

    // MARK: - Смена кадров

    private func step(_ delta: Int, byUser: Bool = true) {
        go(to: (index + delta + items.count) % items.count, forward: delta > 0, byUser: byUser)
    }

    private func go(to position: Int, forward: Bool? = nil, byUser: Bool = true) {
        guard position != index, items.indices.contains(position) else { return }
        if byUser { userSteps += 1 }
        self.forward = forward ?? (position > index)
        trailerPlaying = false
        withAnimation(GMotion.gentle) { index = position }
        shownAt = Date()
    }

    /// Следующий кадр, когда полоска дошла до конца.
    private func autoAdvance() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            // Скрытая витрина ничего не трогает: раньше она четыре раза в
            // секунду сбрасывала отсчёт, и вся невидимая главная
            // перерисовывалась. Отсчёт заново — когда вкладка вернётся.
            guard visible, items.count > 1 else { continue }
            // Под курсором на Mac витрина ждёт: человек читает.
            if hovering {
                shownAt = Date().addingTimeInterval(-min(Date().timeIntervalSince(shownAt), dwell * 0.6))
                continue
            }
            if Date().timeIntervalSince(shownAt) >= dwell { step(1, byUser: false) }
        }
    }

    /// Кадры и логотипы всех слайдов — заранее: смена не должна мигать
    /// пустым прямоугольником.
    private func prefetch() async {
        await RemoteImage.prefetch(items.compactMap { images.url($0.backdropPath, .backdropLarge) })
        let catalog = model.catalog
        let pending = items.filter { logos[key($0)] == nil }.map { (key($0), $0) }
        await withTaskGroup(of: (String, String?).self) { group in
            for (key, item) in pending {
                group.addTask { (key, await LogoCache.shared.path(for: item, catalog: catalog)) }
            }
            for await (key, path) in group {
                guard let url = images.url(path, .posterLarge) else { continue }
                _ = await RemoteImage.image(for: url)
                withAnimation(GMotion.fade) { logos[key] = url }
            }
        }
    }

    private func key(_ item: MediaSummary) -> String { "\(item.kind.rawValue)-\(item.id)" }

    private struct TrailerSlot: Hashable {
        let item: Int
        let visible: Bool
    }

    /// Трейлер подгружается, только если зритель задержался на кадре.
    private func loadTrailer() async {
        trailerPlaying = false
        trailer = nil
        guard heroTrailers, visible else { return }
        let item = current
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled,
              let key = try? await model.catalog.trailers(for: item).first?.key,
              !Task.isCancelled else { return }
        trailer = (item.id, key)
    }
}

// MARK: - Кадр с наплывом

/// Кадр, который медленно приближается к одной из точек.
private struct ShowcaseFrame: View {
    let url: URL?
    let anchor: UnitPoint
    @State private var drift = false

    var body: some View {
        RemoteImage(url: url)
            .scaleEffect(drift ? 1.12 : 1.02, anchor: anchor)
            .onAppear {
                withAnimation(.linear(duration: 16)) { drift = true }
            }
    }
}

// MARK: - Логотип

/// Логотип-надпись фильма, прижатый к левому краю. Пока не загрузился —
/// название текстом.
struct LogoImage: View {
    let url: URL
    let fallback: String
    let size: CGSize
    let titleSize: CGFloat
    @State private var image: PlatformImage?

    init(url: URL, fallback: String, size: CGSize, titleSize: CGFloat) {
        self.url = url
        self.fallback = fallback
        self.size = size
        self.titleSize = titleSize
        _image = State(initialValue: RemoteImage.cached(url))
    }

    var body: some View {
        Group {
            if let image {
                // Рамка — ровно по логотипу: широкая низкая надпись не
                // оставляет над собой пустую полосу до подписи.
                let fitted = Self.fit(image.size, in: size)
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: fitted.width, height: fitted.height, alignment: .bottomLeading)
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 4)
                    .accessibilityLabel(fallback)
            } else {
                Text(fallback)
                    .font(.system(size: titleSize, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
        .task(id: url) {
            if image == nil { image = await RemoteImage.image(for: url) }
        }
    }
}

extension LogoImage {
    /// Размер логотипа в рамке `box` с сохранением пропорций.
    static func fit(_ image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return box }
        let aspect = image.width / image.height
        let width = min(box.width, box.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }
}

/// Логотипы тайтлов: TMDB отдаёт их отдельным запросом, а витрина и
/// карточка просят одно и то же.
actor LogoCache {
    static let shared = LogoCache()
    private var paths: [String: String?] = [:]

    func path(for item: MediaSummary, catalog: TMDBClient) async -> String? {
        let key = "\(item.kind.rawValue)-\(item.id)"
        if let known = paths[key] { return known }
        let path = try? await catalog.logo(for: item)
        paths[key] = .some(path)
        return path
    }
}
