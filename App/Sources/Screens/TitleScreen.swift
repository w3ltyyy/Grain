import SwiftUI
import GrainCore
import GrainRelease
import GrainIndexers
import GrainMetadata
import GrainLibrary

/// Карточка фильма или сериала.
///
/// Сверху — кадр во всю ширину, медленно наплывает; в нём логотип фильма
/// (или название) и строка фактов. Под ним главное действие «Смотреть» и
/// три второстепенных: «Буду смотреть», трейлер, поделиться. Дальше — описание, серии, актёры и похожее. «Смотреть»
/// запускает сразу, если для тайтла уже выбран перевод; в первый раз
/// выезжает лист «Как смотреть».
struct TitleScreen: View {
    let item: MediaSummary
    /// Серия, которую запустить сразу, — так из ленты «Продолжить»
    /// открывается следующая серия.
    var autoplay: EpisodeTarget? = nil

    @Environment(AppModel.self) private var model
    @State private var movie: MovieDetails?
    @State private var show: ShowDetails?
    @State private var season: SeasonDetails?
    @State private var selectedSeason = 1
    @State private var loadError: String?
    @State private var trailers: [Trailer] = []
    @State private var similar: [MediaSummary] = []
    @State private var overviewExpanded = false
    @State private var playingTrailer: Trailer?
    /// Цвет фильма для кнопки «Смотреть».
    @State private var filmColor: Color?
    /// Нашлись ли раздачи: ключ — сезон (у фильма 0). Нет записи — ещё не знаем.
    @State private var available: [Int: Bool] = [:]
    /// Кадр, развёрнутый на весь экран, и плитка, из которой он вырос.
    @State private var stillAnchor: String?
    @State private var viewingStill: String?
    @Namespace private var stillsSpace
    @State private var searchIsSlow = false
    /// Поиск раздач, начатый заранее — пока зритель читает карточку. Нажатие
    /// «Смотреть» или на серию тогда не ждёт индексатор. Ключ — сезон,
    /// у фильма — ноль.
    @State private var searches: [Int: Task<[TorrentCandidate], Error>] = [:]

    @State private var watch = WatchState.idle
    @State private var sheet: SheetContent?
    @State private var destination: Route?
    @State private var autoplayed = false
    @State private var logo: URL?
    @State private var scrolledPastHero = false
    @Environment(\.colorScheme) private var colorScheme
    /// Оценки Кинопоиска и IMDb — приходят чуть позже карточки.
    @State private var externalRatings: ExternalRatings.Ratings?
    @State private var drift = false

    private enum WatchState: Equatable {
        case idle
        case searching
        case failed(String)
    }

    private struct SheetContent: Identifiable {
        let id = UUID()
        let options: WatchOptions
        let target: EpisodeTarget?
        /// Зритель сам попросил выбрать — лист сразу раскрыт.
        var expanded = false
        var notice: String? = nil
    }

    /// Серия, для которой открыт лист перед запуском.
    @State private var episodeSheet: Episode?
    /// Из какой серии вырос лист — туда он и свернётся.
    @State private var panelEpisodeID: Int?

    private var titleKey: String { "\(item.kind.rawValue):\(item.id)" }
    private var remembered: ChoiceMemory.Choice? { model.memory.choice(for: titleKey) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    hero
                    if colorScheme == .light {
                        LinearGradient(colors: [.black.opacity(0.92), GColor.ground], startPoint: .top, endPoint: .bottom)
                            .frame(height: 64)
                    }
                }
                // Шапка растворяется в фоне целиком — кадр вместе с текстом, —
                // пока уезжает вверх: раньше кадр сползал под описание и
                // «Серии» и шумел. Вуалью цвета фона, а не прозрачностью:
                // наплывающий кадр рисуется своим слоем и прозрачность
                // родителя к нему не применялась.
                .overlay {
                    GColor.ground
                        .allowsHitTesting(false)
                        .visualEffect { content, proxy in
                            let scrolled = max(0, -proxy.frame(in: .scrollView(axis: .vertical)).minY)
                            return content.opacity(min(1, scrolled / (Self.heroHeight * 0.75)))
                        }
                }
                VStack(alignment: .leading, spacing: GSpace.section) {
                    // Описание — колонкой читаемой ширины, а не во всю
                    // ширину окна. Кнопки — на кадре, в шапке.
                    about
                        .appear(delay: 0.08)
                        .frame(maxWidth: GPlatform.isMac ? 680 : .infinity, alignment: .leading)
                        // На Mac — по одной линии с названием на кадре.
                        .padding(.leading, GPlatform.isMac ? max(0, 48 - GSpace.gutter) : 4)
                    if !bigFacts.isEmpty {
                        FactsStrip(facts: bigFacts)
                            .appear(delay: 0.11)
                            .padding(.leading, GPlatform.isMac ? max(0, 48 - GSpace.gutter) : 4)
                    }
                    if show != nil { episodes.appear(delay: 0.14) }
                    if let providers { ProvidersShelf(providers: providers, images: model.images) }
                    if !stills.isEmpty || !trailers.isEmpty {
                        StillsShelf(
                            trailers: trailers, stills: stills, images: model.images,
                            namespace: stillsSpace, openedStill: stillAnchor,
                            playTrailer: { playingTrailer = $0 },
                            openStill: { path in
                                withAnimation(GMotion.grow) {
                                    stillAnchor = path
                                    viewingStill = path
                                }
                            }
                        )
                        .appear(delay: 0.16)
                    }
                    if !cast.isEmpty { castRow.appear(delay: 0.17) }
                    if !similar.isEmpty { similarRow.appear(delay: 0.2) }
                }
                .padding(.horizontal, GSpace.gutter)
                .padding(.top, GSpace.l)
                .padding(.bottom, GSpace.xxxl)
            }
        }
        .scrollIndicators(.hidden)
        .debugScrollable()
        #if os(iOS)
        // Отступ под нижнюю панель — постоянный: когда просмотрщик кадров
        // прячет панель, безопасная зона меняется, и прокрученная до конца
        // страница прыгала вниз прямо под открытым кадром.
        .ignoresSafeArea(.container, edges: .bottom)
        .contentMargins(.bottom, 90, for: .scrollContent)
        #endif
        // Кадр уехал — сверху подложка: кнопка «Назад» и кнопки окна не
        // ложатся прямо на «Смотреть» и текст.
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > Self.heroHeight - 140
        } action: { _, past in
            withAnimation(GMotion.fade) { scrolledPastHero = past }
        }
        .overlay(alignment: .top) {
            if scrolledPastHero {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay { Rectangle().fill(GColor.ground.opacity(0.55)) }
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(height: proxy.safeAreaInsets.top + (GPlatform.isMac ? 52 : 56))
                        .ignoresSafeArea()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .overlay {
            StillViewer(stills: stills, anchor: $stillAnchor, current: $viewingStill,
                        images: model.images, namespace: stillsSpace)
        }
        .tabBarHidden(viewingStill != nil)
        // Кнопка «назад» навигации висит над всем — в просмотрщике она лишняя.
        .navigationBarBackButtonHidden(viewingStill != nil)
        .background(GColor.ground)
        .ignoresSafeArea(edges: .top)
        .sensoryFeedback(.selection, trigger: selectedSeason)
        .sensoryFeedback(.error, trigger: watch) { _, new in
            if case .failed = new { return true }
            return false
        }
        .inlineNavigationTitle()
        .clearNavigationBar()
        .task { await loadDetails() }
        .task(id: item.id) {
            let url = model.images.url(item.backdropPath ?? item.posterPath, .backdropLarge)
            if let color = await FilmColor.of(url) { withAnimation(GMotion.cinematic) { filmColor = color } }
        }
        // Есть ли раздачи — по поиску, который карточка и так делает заранее.
        .task(id: "\(availabilityKey)-\(movie != nil)-\(show != nil)") {
            guard movie != nil || show != nil else { return }
            let key = availabilityKey
            guard let found = try? await candidates(season: item.kind == .tv ? key : nil) else { return }
            withAnimation(GMotion.spring) { available[key] = !found.isEmpty }
        }
        .task { await loadExtras() }
        .task { await loadLogo() }
        .task {
            guard let region = Locale.current.region?.identifier,
                  let found = try? await model.catalog.watchProviders(for: item, region: region) else { return }
            withAnimation(Motion.spring) { providers = found }
        }
        .onAppear { qualityWatched = QualityAlerts.isWatching(item) }
        .task(id: movie?.imdbID ?? show?.imdbID) {
            guard let imdb = movie?.imdbID ?? show?.imdbID, !imdb.isEmpty else { return }
            let found = await ExternalRatings.shared.ratings(imdbID: imdb)
            withAnimation(GMotion.gentle) { externalRatings = found }
        }
        .onAppear { model.warmUpEngine() }
        .task(id: selectedSeason) {
            await loadSeason()
            prefetch(season: item.kind == .tv ? selectedSeason : nil)
            await autoplayIfNeeded()
        }
        .task { await autoplayMovieIfNeeded() }
        // На Mac — панели, вырастающие из кнопки, на iPhone — листы.
        .growingPanel(item: $sheet, source: "watch", width: 560, height: 740) { content in
            WatchSheet(title: item.title, item: item, options: content.options, target: content.target,
                       notice: content.notice, expanded: content.expanded, sizesItself: true,
                       initial: remembered) { voice, tier in
                sheet = nil
                let suggested = content.options.voices.first?.identity.key
                start(voice, tier, target: content.target, deliberate: voice.identity.key != suggested)
            }
        }
        .growingPanel(item: $episodeSheet, source: "episode-\(panelEpisodeID ?? 0)", width: 600, height: 760) { episode in
            let target = EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber)
            EpisodeSheet(
                item: item,
                episode: episode,
                progress: model.history.progress(titleKey: titleKey, season: target.season, episode: target.episode),
                remembered: remembered,
                load: { try await options(for: target) },
                onStart: { voice, tier in
                    episodeSheet = nil
                    start(voice, tier, target: target, deliberate: true)
                },
                onResume: { progress in
                    episodeSheet = nil
                    destination = .preparation(session(resuming: progress))
                },
                onDownload: { voice, tier in download(voice, tier, target: target) }
            )
        }
        .growingPanel(isPresented: $showsDownloads, source: "download", width: 600, height: 760) {
            DownloadSheet(
                item: item,
                seasons: show?.regularSeasons ?? [],
                season: selectedSeason,
                runtime: movie?.runtime,
                remembered: remembered,
                loadSeason: { number in
                    if number == season?.seasonNumber { return season }
                    return try? await model.catalog.season(showID: item.id, number: number)
                },
                candidates: { try await candidates(season: $0) }
            )
        }
        .growingPanel(isPresented: $showsSources, source: "watch", width: 560, height: 680) {
            SourcesPanel()
        }
        // Источник добавили — прежние поиски уже не годятся.
        .onChange(of: model.sources.list) {
            searches = [:]
            available = [:]
        }
        .growingPanel(item: $playingTrailer, source: "trailer", width: 860, height: 570) { trailer in
            TrailerSheet(trailer: trailer, title: item.title)
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.hidden)
                .presentationBackground(GColor.surface)
                .environment(\.colorScheme, .dark)
                .closableSheet(width: 860, height: 570)
        }
        .navigationDestination(item: $destination) { route in
            RouteView(route: route)
        }
        .alert("Загрузка", isPresented: Binding(get: { downloadError != nil }, set: { if !$0 { downloadError = nil } })) {
            Button("OK") {}
        } message: {
            Text(downloadError ?? "")
        }
    }

    // MARK: - Шапка

    /// Кадр во всю ширину: медленно наплывает, в нём логотип и факты. При
    /// оттягивании вниз кадр растёт от нижнего края, при прокрутке вверх
    /// отстаёт.
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            // Кадр и затемнение — отдельные слои. Раньше затемнение было
            // наложением на кадр, а кадр всё время медленно наплывает: при
            // прокрутке система рисовала его без наложений, и под описанием
            // висел яркий прямоугольник с резким краем.
            CatalogImage(url: model.images.url(item.backdropPath ?? item.posterPath, .backdropLarge))
                .scaleEffect(drift ? 1.1 : 1.03, anchor: .topTrailing)
                .frame(height: Self.heroHeight)
                .frame(maxWidth: .infinity)
                .clipped()
                .visualEffect { content, proxy in
                    let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                    return content
                        .scaleEffect(y > 0 ? 1 + y / Self.heroHeight : 1, anchor: .bottom)
                        .offset(y: y < 0 ? -y * 0.2 : 0)
                }
                .looping($drift, .easeInOut(duration: 24).repeatForever(autoreverses: true))

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.5), location: 0),
                    .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.4),
                    // Текст на кадре белый в любой теме, поэтому низ
                    // кадра тёмный всегда; в светлой теме переход к
                    // белой странице — отдельной полосой под кадром.
                    .init(color: .black.opacity(0.6), location: 0.68),
                    .init(color: colorScheme == .light ? .black.opacity(0.92) : GColor.ground, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .overlay {
                if GPlatform.isMac {
                    LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5))
                }
            }
            // То же зерно, что на подготовке, только неподвижное.
            .overlay { FilmGrain(animated: false).opacity(0.4) }
            .frame(height: Self.heroHeight)
            // Тянут страницу вниз — затемнение растягивается вместе с
            // кадром. Раньше кадр рос вверх один, и над ним проступала
            // полоса без затемнения и зерна.
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                return content.scaleEffect(x: 1, y: y > 0 ? 1 + y / Self.heroHeight : 1, anchor: .bottom)
            }
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: GSpace.m) {
                Text(eyebrow).gEyebrowStyle(.white.opacity(0.7))
                if let logo {
                    LogoImage(url: logo, fallback: item.title,
                              size: GPlatform.isMac ? CGSize(width: 440, height: 150) : CGSize(width: 280, height: 104),
                              titleSize: GPlatform.isMac ? 52 : 34)
                        .transition(.opacity)
                } else {
                    Text(item.title)
                        .font(.system(size: GPlatform.isMac ? 52 : 34, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .minimumScaleFactor(0.65)
                        .fixedSize(horizontal: false, vertical: true)
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                }
                // Оригинальное название — только когда логотипа нет: логотип
                // и так называет фильм, лишняя строка текста лишь шумит.
                if logo == nil, item.originalTitle != item.title {
                    Text(item.originalTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                metaLine
                    .padding(.top, 2)
                actions
                    .padding(.top, GSpace.s)
                    .padding(.top, GSpace.s)
            }
            .frame(maxWidth: GPlatform.isMac ? 640 : .infinity, alignment: .leading)
            .padding(.horizontal, GPlatform.isMac ? 48 : GSpace.gutter + 4)
            .padding(.bottom, GSpace.s)
            .environment(\.colorScheme, .dark)
            .animation(GMotion.gentle, value: logo)
            .appear()
        }
        // Отстающий кадр не выглядывает из-под шапки снизу, а вверх
        // при оттягивании растёт свободно.
        .mask(alignment: .bottom) { Rectangle().frame(height: Self.heroHeight + 2000) }
    }

    nonisolated private static var heroHeight: CGFloat {
        #if os(macOS)
        640
        #else
        590
        #endif
    }

    private var eyebrow: String {
        item.kind == .movie ? String(localized: "Фильм") : String(localized: "Сериал")
    }

    /// Оценки значками и факты одной тихой строкой:
    /// «[КП 8.7] [IMDb 8.7]   2014 · 2 ч 49 мин · Приключения, Драма».
    /// Не влезает в ширину (телефон) — значки встают над фактами.
    private var metaLine: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            factsText
            if !scores.isEmpty {
                RatingsRow(scores: scores)
                    .transition(.opacity)
            }
        }
        .animation(GMotion.gentle, value: externalRatings)
    }

    /// Кинопоиск и IMDb; TMDB — только если других оценок нет: у нас его
    /// знают меньше.
    private var scores: [RatingsRow.Score] {
        var list: [RatingsRow.Score] = []
        if AppLanguage.isRussian, let kp = externalRatings?.kinopoisk { list.append(.init(source: String(localized: "Кинопоиск"), value: kp)) }
        if let imdb = externalRatings?.imdb { list.append(.init(source: "IMDb", value: imdb)) }
        if list.isEmpty || !AppLanguage.isRussian, item.voteAverage > 0 { list.append(.init(source: "TMDB", value: item.voteAverage)) }
        return list
    }

    /// «2014 · 2 ч 49 мин · Приключения, Драма» — приглушённо, без жирного.
    private var factsText: some View {
        let genres = (movie?.genres ?? show?.genres ?? []).prefix(2)
            .map(\.name.capitalizedFirst)
        let parts = [facts, genres.joined(separator: ", ")].filter { !$0.isEmpty }
        return Text(parts.joined(separator: " · "))
            .font(.system(size: 14, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
            .contentTransition(.opacity)
            .animation(Motion.spring, value: facts)
    }

    /// Год, длительность, сезоны.
    private var facts: String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let runtime = movie?.runtime, runtime > 0 { parts.append(Self.duration(runtime)) }
        if let show {
            let count = show.regularSeasons.count
            parts.append("\(count) " + Plural.form(count, "сезон", "сезона", "сезонов"))
        }
        return parts.joined(separator: " · ")
    }

    private var overview: String { movie?.summary.overview ?? show?.summary.overview ?? item.overview }
    private var cast: [CastMember] { movie?.cast ?? show?.cast ?? [] }

    // MARK: - Смотреть

    /// Действия на кадре: «Смотреть» и три круглые кнопки — как на
    /// витрине главной. Ниже — тихая строка с выбранным переводом.
    private var actions: some View {
        let saved = model.isInWatchlist(item)
        let size: GButton.Size = .large
        return VStack(alignment: .leading, spacing: GSpace.m) {
            HStack(spacing: GSpace.s) {
                if let lockTitle {
                    LockedWatchButton(title: lockTitle)
                        .transition(.blurReplace)
                } else {
                    Button {
                        if let local = localFile {
                            model.player.play(PlaybackBuilder.local(local, model: model))
                        } else if let resume = resumable {
                            destination = .preparation(session(resuming: resume))
                        } else {
                            Task { await startWatching(target: defaultTarget, forceSheet: false) }
                        }
                    } label: {
                        // Не влезает «Продолжить с 1:36» рядом с тремя
                        // кнопками — остаётся «С 1:36», а не «Продолжи…».
                        ViewThatFits(in: .horizontal) {
                            GButtonLabel(
                                title: watch == .searching ? searchingTitle : watchTitle,
                                symbol: "play.fill", size: size, isLoading: watch == .searching
                            )
                            GButtonLabel(
                                title: watch == .searching ? String(localized: "Ищем…") : watchShortTitle,
                                symbol: "play.fill", size: size, isLoading: watch == .searching
                            )
                        }
                        .frame(maxWidth: GPlatform.isMac ? nil : .infinity)
                        .contentTransition(.opacity)
                    }
                    // Цвета фильма — единственное цветное место интерфейса.
                    .buttonStyle(FilmButtonStyle(tint: filmColor))
                    .task(id: watch == .searching) { await noticeSlowSearch() }
                    .panelSource("watch")
                    .disabled(watch == .searching || (item.kind == .movie && movie == nil && loadError == nil && localFile == nil))
                    .transition(.blurReplace)
                }

                ActionCluster {
                    if lockTitle != nil {
                        bellButton
                            .transition(.scale.combined(with: .opacity))
                    }
                    Button {
                        withAnimation(Motion.spring) { _ = model.toggleWatchlist(item) }
                    } label: {
                        Image(systemName: saved ? "checkmark" : "plus")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(ClusterIconStyle(isOn: saved))
                    .help(saved ? "Убрать из «Буду смотреть»" : "Буду смотреть")
                    .accessibilityLabel(saved ? "В списке" : "Буду смотреть")
                    // Заперто — загрузка и «Поделиться» уходят: замку нужно
                    // место для даты.
                    if lockTitle == nil {
                        downloadButton
                            .transition(.scale.combined(with: .opacity))
                        ShareLink(item: shareURL, subject: Text(item.title), message: Text("«\(item.title)» — посмотри")) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(ClusterIconStyle())
                        .help("Поделиться")
                        .accessibilityLabel("Поделиться")
                        .transition(.scale.combined(with: .opacity))
                    }
                }
            }

            if let resume = resumable, resume.duration > 0 {
                GProgressBar(resume.fraction, height: 4)
                    .frame(maxWidth: GPlatform.isMac ? 300 : .infinity)
            }

            if lockTitle == nil { choiceLine }

            if case .failed(let message) = watch {
                GBanner(message, symbol: "exclamationmark.triangle.fill", tone: .warning)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if item.kind == .movie, lockTitle == nil, qualityWatched || (isWatchFailed && nothingFound) {
                qualityAlertButton
                    .transition(.opacity)
            }
        }
        .animation(Motion.spring, value: watch)
        .animation(GMotion.spring, value: lockTitle)
    }

    @State private var qualityWatched = false
    /// Источники ответили, а раздач нет — тогда и предлагаем «Сообщить,
    /// когда выйдет». Источник не ответил — это о сети, а не о фильме.
    @State private var nothingFound = false
    @State private var providers: WatchProviders?
    @State private var showsDownloads = false
    @State private var showsSources = false
    @State private var downloadError: String?

    /// Загрузка прямо с карточки: у фильма — лист с переводом и качеством,
    /// у сериала — выбор серий и сезонов. Пока что-то качается, значок
    /// показывает ход.
    private var downloadButton: some View {
        let records = model.downloads.records(titleKey: titleKey)
        let active = records.filter { !$0.isFinished }
        let shown = active.first { $0.status == .downloading } ?? active.first
        return Button {
            if model.sources.isEmpty, records.isEmpty { showsSources = true } else { showsDownloads = true }
        } label: {
            if let shown {
                DownloadRing(record: shown, onImage: true).frame(width: 24, height: 24)
            } else {
                Image(systemName: item.kind == .movie && !records.isEmpty ? "checkmark" : "arrow.down")
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(ClusterIconStyle(isOn: item.kind == .movie && shown == nil && !records.isEmpty))
        .panelSource("download")
        .disabled(item.kind == .movie ? movie == nil && records.isEmpty : show == nil)
        .help("Скачать")
        .accessibilityLabel("Скачать")
    }

    /// Серия из её окна — сразу в очередь.
    private func download(_ voice: WatchOptions.Voice, _ tier: WatchOptions.Tier, target: EpisodeTarget) {
        let session = WatchSession(
            item: item, candidate: tier.best, target: target, voice: voice.identity.label,
            alternates: Array(tier.alternatives.prefix(5)), runtime: season?.typicalRuntime
        )
        do {
            try model.downloads.enqueue([DownloadPlan(
                session: session,
                details: PlaybackBuilder.label(season: target.season, episode: target.episode),
                expectedBytes: tier.best.watchedBytes
            )])
            DownloadAlerts.requestPermission()
        } catch {
            downloadError = (error as? DownloadManager.EnqueueError)?.message ?? error.localizedDescription
        }
    }

    /// Ключ поиска раздач: сезон у сериала, 0 у фильма.
    private var availabilityKey: Int { item.kind == .tv ? selectedSeason : 0 }

    /// Вместо «Смотреть» — замок: фильм ещё не вышел или раздач нет. Уже
    /// начатое не запирается: его продолжают с той же раздачи.
    private var lockTitle: String? {
        guard resumable == nil, localFile == nil else { return nil }
        let releaseDate: String?
        if item.kind == .movie {
            releaseDate = movie?.summary.date ?? item.date
            if !ReleaseDate.isFuture(releaseDate),
               let status = movie?.status, ["Post Production", "In Production", "Planned", "Rumored"].contains(status) {
                return String(localized: "Ещё не вышел")
            }
        } else {
            releaseDate = season?.episodes.first?.airDate
                ?? show?.regularSeasons.first { $0.seasonNumber == selectedSeason }?.airDate
        }
        if ReleaseDate.isFuture(releaseDate), let date = releaseDate.flatMap(ReleaseDate.parse) {
            return String(localized: "Выйдет \(ReleaseDate.short(date))")
        }
        if available[availabilityKey] == false { return String(localized: "Раздач пока нет") }
        return nil
    }

    /// Колокольчик рядом с замком: сообщить, когда появится раздача.
    private var bellButton: some View {
        Button {
            if qualityWatched {
                QualityAlerts.unwatch(item)
                withAnimation(Motion.spring) { qualityWatched = false }
            } else {
                Task {
                    let ok = await QualityAlerts.watch(item)
                    withAnimation(Motion.spring) { qualityWatched = ok }
                }
            }
        } label: {
            Image(systemName: qualityWatched ? "bell.fill" : "bell")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(ClusterIconStyle(isOn: qualityWatched))
        .help(qualityWatched ? "Не сообщать" : "Сообщить, когда выйдет")
        .symbolEffect(.bounce, value: qualityWatched)
        .accessibilityLabel(qualityWatched ? "Сообщим, когда выйдет" : "Сообщить, когда выйдет")
    }

    private var bigFacts: [FactsStrip.Fact] {
        if let movie { return FactsStrip.movieFacts(movie) }
        if let show { return FactsStrip.showFacts(show) }
        return []
    }

    private var stills: [String] { movie?.stills ?? show?.stills ?? [] }

    private var isWatchFailed: Bool {
        if case .failed = watch { return true }
        return false
    }

    /// Раздач нет или только экранки — «Сообщить, когда выйдет». Уже
    /// следим — тихое «Сообщим, когда выйдет · Не надо».
    private var qualityAlertButton: some View {
        Button {
            if qualityWatched {
                QualityAlerts.unwatch(item)
                withAnimation(Motion.spring) { qualityWatched = false }
            } else {
                Task {
                    let ok = await QualityAlerts.watch(item)
                    withAnimation(Motion.spring) { qualityWatched = ok }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: qualityWatched ? "bell.fill" : "bell")
                    .font(.system(size: 12, weight: .semibold))
                if qualityWatched {
                    Text("Сообщим, когда выйдет в хорошем качестве").foregroundStyle(.white.opacity(0.75))
                    Text("· Не надо").foregroundStyle(.white.opacity(0.45))
                } else {
                    Text("Сообщить, когда выйдет в хорошем качестве").foregroundStyle(.white.opacity(0.92))
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.white.opacity(qualityWatched ? 0.06 : 0.12), in: .capsule)
        }
        .buttonStyle(.pressable(scale: 0.97))
        .onAppear { qualityWatched = QualityAlerts.isWatching(item) }
    }

    /// «Официальный дубляж · Full HD — Изменить». Пока выбора нет — тихое
    /// «Выбрать перевод и качество»: по «Смотреть» приложение подберёт само.
    private var choiceLine: some View {
        Button {
            Task { await startWatching(target: defaultTarget, forceSheet: true) }
        } label: {
            HStack(spacing: 6) {
                if let remembered, let label = rememberedLabel(remembered) {
                    Text(label).foregroundStyle(.white.opacity(0.7))
                    Text("·").foregroundStyle(.white.opacity(0.35))
                    Text("Изменить").foregroundStyle(.white.opacity(0.92))
                } else {
                    Text("Выбрать перевод и качество").foregroundStyle(.white.opacity(0.7))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .disabled(watch == .searching)
    }

    private var shareURL: URL {
        URL(string: "https://www.themoviedb.org/\(item.kind == .movie ? "movie" : "tv")/\(item.id)")!
    }

    /// Слоган и описание: четыре строки, остальное — по «Ещё».
    @ViewBuilder
    private var about: some View {
        if movie?.tagline?.isEmpty == false || !overview.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let tagline = movie?.tagline, !tagline.isEmpty {
                    // В каталоге слоган бывает уже в кавычках — не удваиваем.
                    Text("«\(tagline.trimmingCharacters(in: CharacterSet(charactersIn: "«»\"“” ")))»")
                        .font(.system(size: GPlatform.isMac ? 19 : 17, weight: .medium).italic())
                        .foregroundStyle(GColor.textPrimary)
                }
                if !overview.isEmpty {
                    Text(overview)
                        .font(.gBody)
                        .foregroundStyle(GColor.textSecondary)
                        .lineSpacing(3)
                        .lineLimit(overviewExpanded ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                    if overview.count > 220 {
                        GButton(overviewExpanded ? String(localized: "Свернуть") : String(localized: "Ещё"), variant: .ghost, size: .small) {
                            withAnimation(Motion.spring) { overviewExpanded.toggle() }
                        }
                        // Надпись — ровно по краю текста: у маленькой кнопки поля 11.
                        .padding(.leading, -11)
                    }
                }
            }
        }
    }

    private var watchTitle: String {
        if let resume = resumable {
            if let season = resume.season, let episode = resume.episode {
                return String(localized: "Продолжить S\(season)E\(episode)")
            }
            return String(localized: "Продолжить с \(Self.clock(resume.position))")
        }
        guard show != nil, let target = defaultTarget else { return String(localized: "Смотреть") }
        return String(localized: "Смотреть S\(target.season)E\(target.episode)")
    }

    /// Короткая подпись, когда полная не влезает.
    private var watchShortTitle: String {
        if let resume = resumable {
            if let season = resume.season, let episode = resume.episode { return "S\(season)E\(episode)" }
            return String(localized: "С \(Self.clock(resume.position))")
        }
        guard show != nil, let target = defaultTarget else { return String(localized: "Смотреть") }
        return "S\(target.season)E\(target.episode)"
    }

    /// Последнее недосмотренное в этом тайтле — его и продолжаем.
    private var resumable: WatchProgress? {
        guard let latest = model.history.latest(titleKey: titleKey),
              latest.resumePosition != nil else { return nil }
        return latest
    }

    /// Какую серию предложить: следующую после досмотренной, иначе
    /// первую серию выбранного сезона.
    private var defaultTarget: EpisodeTarget? {
        guard show != nil else { return nil }
        if let latest = model.history.latest(titleKey: titleKey), latest.isFinished,
           let s = latest.season, let e = latest.episode,
           let next = nextEpisode(
               season: s, episode: e + 1,
               episodesInSeason: s == season?.seasonNumber ? season?.episodes.count : nil,
               lastSeason: show?.regularSeasons.last?.seasonNumber
           ) {
            return EpisodeTarget(season: next.season, episode: next.episode)
        }
        return EpisodeTarget(season: selectedSeason, episode: season?.episodes.first?.episodeNumber ?? 1)
    }

    /// Продолжение идёт на той же раздаче, что и в прошлый раз: другой
    /// рип может отличаться монтажом.
    private func session(resuming progress: WatchProgress) -> WatchSession {
        WatchSession(
            item: item,
            candidate: progress.candidate,
            target: progress.season.flatMap { s in progress.episode.map { EpisodeTarget(season: s, episode: $0) } },
            voice: progress.voice
        )
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: - Автозапуск

    /// Следующая серия из ленты «Продолжить». Номер проверяется по сезону:
    /// восьмая серия семисерийного сезона — это первая серия следующего.
    private func autoplayIfNeeded() async {
        guard !autoplayed, let autoplay, show != nil else { return }
        if season?.seasonNumber != autoplay.season, selectedSeason != autoplay.season {
            selectedSeason = autoplay.season
            return
        }
        guard season?.seasonNumber == autoplay.season else { return }
        autoplayed = true
        guard let next = nextEpisode(
            season: autoplay.season, episode: autoplay.episode,
            episodesInSeason: season?.episodes.count,
            lastSeason: show?.regularSeasons.last?.seasonNumber
        ) else {
            watch = .failed(String(localized: "Это была последняя серия."))
            return
        }
        if next.season != selectedSeason { selectedSeason = next.season }
        await startWatching(target: EpisodeTarget(season: next.season, episode: next.episode), forceSheet: false)
    }

    private func autoplayMovieIfNeeded() async {
        guard !autoplayed, autoplay != nil, item.kind == .movie else { return }
        while movie == nil, loadError == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        autoplayed = true
        await startWatching(target: nil, forceSheet: false)
    }

    /// Подпись запомненного выбора: «Официальный дубляж · Full HD».
    private func rememberedLabel(_ choice: ChoiceMemory.Choice) -> String? {
        [VoiceIdentity.label(forKey: choice.voiceKey).map(VoiceIdentity.display), choice.tier.label].compactMap { $0 }.joined(separator: " · ")
    }

    /// Варианты для фильма или серии: только раздачи, где эта серия есть,
    /// закреплённая за сериалом раздача — первой.
    private func options(for target: EpisodeTarget?) async throws -> WatchOptions {
        let candidates = try await candidates(season: target?.season)
        return WatchOptionsBuilder().build(
            from: candidates,
            preferences: model.preferences,
            remembered: remembered?.voiceKey,
            learned: model.memory.learned,
            season: target?.season,
            episode: target?.episode,
            preferring: model.memory.pinnedSource(for: titleKey),
            nativeRussian: VoiceIdentity.isRussianTitle(item.originalTitle)
        )
    }

    /// Запуск выбранного: запоминаем выбор и открываем подготовку.
    private func start(_ voice: WatchOptions.Voice, _ tier: WatchOptions.Tier, target: EpisodeTarget?, deliberate: Bool = false) {
        model.memory.record(.init(voiceKey: voice.identity.key, tier: tier.tier), for: titleKey, deliberate: deliberate)
        destination = .preparation(WatchSession(
            item: item, candidate: tier.best, target: target, voice: voice.identity.label,
            alternates: tier.alternatives,
            reserves: Self.reserves(voice, around: tier),
            runtime: movie?.runtime ?? season?.typicalRuntime
        ))
    }

    /// Только отладка: запуск без листа, чтобы проверять подготовку и
    /// плеер в симуляторе без касаний (`GRAIN_AUTOSTART=1`).
    private static var autostartForTesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["GRAIN_AUTOSTART"] != nil
        #else
        false
        #endif
    }

    /// Лучшие раздачи того же перевода в других качествах: сначала ниже
    /// выбранного — они легче и быстрее, потом выше.
    static func reserves(_ voice: WatchOptions.Voice, around tier: WatchOptions.Tier) -> [TorrentCandidate] {
        guard let index = voice.tiers.firstIndex(where: { $0.tier == tier.tier }) else { return [] }
        let lower = voice.tiers[(index + 1)...].map(\.best)
        let higher = voice.tiers[..<index].reversed().map(\.best)
        return Array((lower + higher).prefix(3))
    }

    /// Скачанный файл того, что запустит «Смотреть».
    private var localFile: DownloadRecord? {
        if item.kind == .movie { return model.downloads.finished(titleKey: titleKey, season: nil, episode: nil) }
        if let resume = resumable {
            return model.downloads.finished(titleKey: titleKey, season: resume.season, episode: resume.episode)
        }
        guard let target = defaultTarget else { return nil }
        return model.downloads.finished(titleKey: titleKey, season: target.season, episode: target.episode)
    }

    private func startWatching(target: EpisodeTarget?, forceSheet: Bool) async {
        // Скачано — играет с диска, раздачи и интернет не нужны.
        if !forceSheet, let local = model.downloads.finished(titleKey: titleKey, season: target?.season, episode: target?.episode) {
            model.player.play(PlaybackBuilder.local(local, model: model))
            return
        }
        watch = .searching
        nothingFound = false
        do {
            let options = try await options(for: target)
            guard !options.isEmpty else {
                nothingFound = true
                watch = .failed(target == nil
                    ? String(localized: "Раздач не нашлось. Возможно, фильм ещё не вышел в хорошем качестве.")
                    : String(localized: "Раздач с этой серией не нашлось."))
                return
            }
            watch = .idle

            // Выбор уже сделан раньше и такой перевод есть — запускаем сразу.
            // Нет его в этом сезоне — не подменяем другим молча, а спрашиваем.
            // «Озвучка не указана» — не выбор, а отсутствие сведений: с ней
            // молча не запускаем, а показываем лист, где первым будет
            // понятный перевод.
            if !forceSheet, let remembered, remembered.voiceKey != VoiceIdentity.unknown.key,
               let voice = options.voice(remembered.voiceKey),
               let tier = voice.tier(remembered.tier) ?? voice.tier(voice.recommendedTier) {
                start(voice, tier, target: target)
            } else if Self.autostartForTesting, let pick = options.recommended {
                start(pick.voice, pick.tier, target: target)
            } else {
                let notice: String? = remembered.flatMap { choice in
                    options.voice(choice.voiceKey) == nil
                        ? String(localized: "«\(rememberedLabel(choice) ?? String(localized: "Прежний перевод"))» здесь не нашлось — выберите другой.")
                        : nil
                }
                sheet = SheetContent(options: options, target: target, expanded: forceSheet,
                                     notice: forceSheet ? nil : notice)
            }
        } catch IndexerError.noSources {
            watch = .idle
            showsSources = true
        } catch let error as IndexerError {
            GrainLog.search.error("Поиск раздач «\(item.title, privacy: .public)»: \(error.message, privacy: .public)")
            watch = .failed(error.message)
        } catch {
            watch = .failed(error.localizedDescription)
        }
    }

    private var searchingTitle: String {
        searchIsSlow ? String(localized: "Источник отвечает долго…") : String(localized: "Ищем раздачи…")
    }

    private func noticeSlowSearch() async {
        searchIsSlow = false
        guard watch == .searching, (try? await Task.sleep(for: .seconds(8))) != nil else { return }
        withAnimation(GMotion.fade) { searchIsSlow = true }
    }

    /// Запрос к индексатору из карточки каталога: IMDb-ID для точного
    /// поиска и хронометраж, чтобы восстановить разрешение по битрейту.
    private func indexerQuery(season number: Int?) async throws -> IndexerQuery {
        // Поиск запускается заранее, при открытии карточки, а подробности
        // приходят чуть позже. Раньше он падал с «карточка не загружена»,
        // и первое нажатие «Смотреть» показывало ошибку — срабатывало
        // только второе.
        let deadline = Date().addingTimeInterval(15)
        while movie == nil, show == nil, loadError == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        if let movie {
            return IndexerQuery(
                imdbID: movie.imdbID, tmdbID: movie.summary.id,
                title: movie.summary.title, originalTitle: movie.summary.originalTitle,
                year: movie.summary.year, mediaType: .movie, runtimeMinutes: movie.runtime
            )
        }
        guard let show else {
            // Каталог не ответил — ищем по тому, что известно из списка:
            // название, оригинальное название и год.
            return IndexerQuery(
                title: item.title, originalTitle: item.originalTitle, year: item.year,
                season: item.kind == .tv ? number : nil,
                mediaType: item.kind == .tv ? .series : .movie
            )
        }
        let details = number == season?.seasonNumber ? season : nil
        return CatalogQuery.show(show, season: number, details: details)
    }


    // MARK: - Серии

    /// «8 серий · вышел в 2019».
    @ViewBuilder
    private var episodes: some View {
        if let show {
            VStack(alignment: .leading, spacing: GSpace.m) {
                Text("Серии")
                    .font(.gSection)
                    .foregroundStyle(GColor.textPrimary)
                if show.regularSeasons.count > 1 {
                    SeasonPicker(seasons: show.regularSeasons, selection: $selectedSeason) { number in
                        seasonFinished(number, of: show)
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: GSpace.m) {
                            if season == nil {
                                ForEach(0..<3, id: \.self) { _ in
                                    SkeletonBlock(cornerRadius: GRadius.l)
                                        .frame(width: EpisodeCard.width, height: EpisodeCard.width * 9 / 16)
                                }
                            }
                            ForEach(season?.episodes ?? []) { episode in
                                let progress = model.history.progress(
                                    titleKey: titleKey, season: episode.seasonNumber, episode: episode.episodeNumber
                                )
                                Button {
                                    // Серия не запускается вслепую: лист покажет,
                                    // откуда она пойдёт, и даст всё поменять.
                                    let local = model.downloads.finished(
                                        titleKey: titleKey, season: episode.seasonNumber, episode: episode.episodeNumber
                                    )
                                    if model.sources.isEmpty, local == nil {
                                        showsSources = true
                                        return
                                    }
                                    panelEpisodeID = episode.id
                                    episodeSheet = episode
                                } label: {
                                    EpisodeCard(episode: episode, images: model.images, progress: progress,
                                                isNext: episode.id == nextEpisodeID)
                                        .panelSource("episode-\(episode.id)")
                                }
                                .buttonStyle(.pressable(scale: 0.97))
                                .id(episode.id)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, GSpace.gutter)
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .horizontalScrollRegion()
                    .padding(.horizontal, -GSpace.gutter)
                    // Лента сама встаёт на серию, которую смотреть дальше.
                    .task(id: "\(selectedSeason)-\(season?.episodes.count ?? 0)") {
                        guard let next = nextEpisodeID else { return }
                        try? await Task.sleep(for: .milliseconds(150))
                        withAnimation(GMotion.cinematic) { proxy.scrollTo(next, anchor: .leading) }
                    }
                }
            }
        }
    }

    /// Первая не досмотренная серия сезона после последней начатой.
    private var nextEpisodeID: Int? {
        guard let episodes = season?.episodes, !episodes.isEmpty else { return nil }
        let watched = episodes.filter {
            model.history.progress(titleKey: titleKey, season: $0.seasonNumber, episode: $0.episodeNumber) != nil
        }
        guard let last = watched.last else { return nil }
        let lastProgress = model.history.progress(titleKey: titleKey, season: last.seasonNumber, episode: last.episodeNumber)
        if lastProgress?.isFinished == false { return last.id }
        return episodes.first { $0.episodeNumber > last.episodeNumber }?.id
    }

    /// Все серии сезона досмотрены.
    private func seasonFinished(_ number: Int, of show: ShowDetails) -> Bool {
        guard let count = show.regularSeasons.first(where: { $0.seasonNumber == number })?.episodeCount, count > 0 else { return false }
        let finished = model.history.entries.values.filter {
            $0.titleKey == titleKey && $0.season == number && $0.isFinished
        }.count
        return finished >= count
    }

    // MARK: - Раздачи заранее

    private func prefetch(season: Int?) {
        let key = season ?? 0
        guard searches[key] == nil else { return }
        searches[key] = Task { [model] in
            let query = try await indexerQuery(season: season)
            return try await model.searchIndexer.search(query)
        }
    }

    /// Раздачи сезона или фильма. Упавший заранее поиск не залипает:
    /// следующее нажатие пробует снова.
    private func candidates(season: Int?) async throws -> [TorrentCandidate] {
        let key = season ?? 0
        if searches[key] == nil { prefetch(season: season) }
        do {
            return try await searches[key]!.value
        } catch {
            searches[key] = nil
            throw error
        }
    }

    // MARK: - Люди и похожее

    private var castRow: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "В ролях"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: GSpace.l) {
                    ForEach(cast.prefix(15)) { person in
                        NavigationLink(value: Route.person(person.id)) {
                            VStack(spacing: GSpace.s) {
                                RemoteImage(url: model.images.url(person.profilePath, .profile))
                                    .frame(width: GPlatform.isMac ? 84 : 72, height: GPlatform.isMac ? 84 : 72)
                                    .clipShape(.circle)
                                    .overlay { Circle().strokeBorder(GColor.hairline) }
                                    .hoverLift()
                                VStack(spacing: 2) {
                                    Text(person.name)
                                        .font(.gCardTitle)
                                        .foregroundStyle(GColor.textPrimary)
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                    if let character = person.character, !character.isEmpty {
                                        Text(character)
                                            .font(.gCaption)
                                            .foregroundStyle(GColor.textTertiary)
                                            .multilineTextAlignment(.center)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .frame(width: GPlatform.isMac ? 100 : 84)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .horizontalScrollRegion()
            .scrollClipDisabled()
        }
    }

    private var similarRow: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "Похожее"))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: GSpace.l) {
                    ForEach(similar.prefix(15)) { other in
                        NavigationLink(value: Route.title(other)) {
                            PosterCard(item: other, images: model.images, width: GSize.posterSmall + 8)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .horizontalScrollRegion()
            .scrollClipDisabled()
        }
    }

    // MARK: - Загрузка

    private func loadLogo() async {
        let path = await LogoCache.shared.path(for: item, catalog: model.catalog)
        guard let url = model.images.url(path, .posterLarge), await RemoteImage.image(for: url) != nil else { return }
        withAnimation(GMotion.gentle) { logo = url }
    }

    private func loadDetails() async {
        do {
            switch item.kind {
            case .movie:
                movie = try await model.catalog.movie(id: item.id)
                prefetch(season: nil)
            case .tv:
                let details = try await model.catalog.show(id: item.id)
                show = details
                if let first = details.regularSeasons.first?.seasonNumber, selectedSeason != first {
                    selectedSeason = first
                }
            }
        } catch let error as TMDBClient.TMDBError {
            loadError = error.message
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadSeason() async {
        guard item.kind == .tv else { return }
        let loaded = try? await model.catalog.season(showID: item.id, number: selectedSeason)
        withAnimation(Motion.spring) { season = loaded }
    }

    /// Трейлеры и похожее — вторым потоком: карточка не должна их ждать.
    private func loadExtras() async {
        async let videos = model.catalog.trailers(for: item)
        async let related = model.catalog.recommendations(for: item)
        let loadedTrailers = (try? await videos) ?? []
        let loadedSimilar = ((try? await related) ?? []).filter { $0.posterPath != nil }
        withAnimation(Motion.spring) {
            trailers = loadedTrailers
            similar = loadedSimilar
        }
    }

    private static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? String(localized: "\(minutes / 60) ч \(minutes % 60) мин") : String(localized: "\(minutes) мин")
    }
}

