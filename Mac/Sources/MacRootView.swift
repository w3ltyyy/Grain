import SwiftUI
import GrainRelease
import GrainCore
import GrainPlayer

/// Окно Grain: те же экраны, что на iPhone, и плавающая панель разделов
/// внизу. Плеер разворачивается поверх всего окна, свёрнутый — живёт
/// небольшим окошком в углу и не мешает листать каталог.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    /// Разделы, которые уже открывали: они живут дальше, а не создаются
    /// заново при каждом переключении — лента не грузится с нуля и не
    /// теряет место прокрутки.
    @State private var visited: [String] = []
    /// Раздел на экране.
    @State private var shown = ""
    /// Раздел, который уезжает, пока новый въезжает.
    @State private var previous: String?
    /// Раздел, который считает себя открытым: витрина и трейлеры главной
    /// включаются по нему. Переключается, когда движение уже закончилось,
    /// — иначе в последний миг анимации разом просыпался весь раздел и
    /// она подтормаживала.
    @State private var active = ""
    @State private var switchTask: Task<Void, Never>?

    /// Порядок разделов — как в нижней панели: от него зависит, в какую
    /// сторону уезжает экран.
    private static let order = ["home", "search", "downloads", "profile", "settings", "catalog"]

    private var center: PlayerCenter { model.player }
    private var playerCoversWindow: Bool { center.isActive && center.mode == .full }

    var body: some View {
        @Bindable var model = model
        ZStack {
            // Навигация — только нижняя панель. Боковая занимала половину
            // окна и закрывала ленту — её убрали.
            content
                // Лента уходит под панель, но последняя строка над ней не прячется.
                .safeAreaPadding(.bottom, 76)
                .overlay(alignment: .bottom) {
                    if !model.dockHidden {
                        VStack(spacing: 10) {
                            MacUpdateBanner()
                            MacDock()
                        }
                        .padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(GMotion.grow, value: model.dockHidden)
            // Под развёрнутым плеером разделы и панель не видны — и для
            // VoiceOver тоже.
            .accessibilityHidden(playerCoversWindow)
            .overlay(alignment: .bottomTrailing) {
                if center.isActive, center.mode == .mini {
                    MacMiniPlayer()
                        .padding(20)
                        // Над нижней панелью, а не поверх неё.
                        .padding(.bottom, 66)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }

            if playerCoversWindow {
                MacPlayerView()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(2)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: playerCoversWindow)
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: center.mode)
        // Плеер во всё окно — без панели заголовка: кадр до самого верха.
        .toolbarVisibility(playerCoversWindow ? .hidden : .automatic, for: .windowToolbar)
        .background { MacPlaybackTicker() }
        // Двумя пальцами вправо — назад, как в Safari.
        .onAppear {
            SwipeRouter.shared.install()
            MacUpdater.shared.start()
        }
        // Переход из уведомления или ссылки открывается на главной.
        .onChange(of: model.pendingRoute) { _, route in
            if route != nil { model.selectedTab = "home" }
        }
        // Новый зритель — знакомство: жанры и перевод.
        .tasteOnboarding(model: model)
        // Только что связали устройство, а зрителей несколько.
        .growingPanel(isPresented: Binding(get: { model.sync.asksWhoIsWatching }, set: { model.sync.asksWhoIsWatching = $0 }), width: 560, height: 560) {
            ProfilePicker(firstTime: true)
                .closableSheet(width: 560, height: 560)
        }
        .sheet(item: $model.openedMagnet) { candidate in
            NavigationStack {
                PreparationScreen(session: WatchSession(candidate: candidate))
                    .environment(\.isInSheet, true)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Закрыть") { model.openedMagnet = nil }
                        }
                    }
            }
            .frame(minWidth: 760, minHeight: 620)
            .environment(model)
        }
    }

    /// Разделы стопкой: на экране один, остальные невидимы.
    ///
    /// Смена — мягкая: новый раздел проявляется, чуть съезжая со стороны
    /// своей вкладки, старый гаснет и отходит в другую сторону. Сдвиг
    /// маленький, поэтому края страницы не видно — она возникает из
    /// темноты, а не въезжает плоским листом. Ни размытия, ни поворота: они
    /// рисуют страницу отдельным слоем по её рамке, и на время движения
    /// обрезали всё, что заходит под заголовок окна и под панель, — раздел
    /// показывался урезанным и «дорастал» после анимации. И стоили кадров.
    ///
    /// Рамка каждого раздела — всё окно, а отступы под заголовок и панель
    /// возвращаются ему как безопасная зона: кадры и ленты уходят под них.
    private var content: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let insets = proxy.safeAreaInsets
            ZStack {
                ForEach(visited, id: \.self) { tab in
                    let place = placement(of: tab, width: width)
                    section(tab)
                        .id("\(tab)-\(model.themeRevision)")
                        .safeAreaPadding(.top, insets.top)
                        .safeAreaPadding(.bottom, insets.bottom)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .environment(\.tabIsActive, tab == active)
                        .scaleEffect(place.scale)
                        .offset(x: place.x)
                        .opacity(place.opacity)
                        .allowsHitTesting(tab == shown)
                        .accessibilityHidden(tab != shown)
                        .zIndex(tab == shown ? 2 : tab == previous ? 1 : 0)
                }
            }
        }
        .ignoresSafeArea(.container)
        // Под разделами — фон кинозала, а не серый фон окна.
        .background(GColor.ground)
        .onChange(of: model.selectedTab, initial: true) { _, tab in switchTo(tab) }
        // Остальные разделы раскладываются заранее, пока смотрят главную.
        .task {
            try? await Task.sleep(for: .seconds(2.5))
            for tab in Self.order where tab != "catalog" && !visited.contains(tab) {
                visited.append(tab)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        // Название окна — в панели навигации.
        .toolbar(removing: .title)
    }

    private struct Placement {
        var x: CGFloat = 0
        var opacity: Double = 1
        var scale: CGFloat = 1
    }

    /// Где стоит раздел: небольшой сдвиг, масштаб и прозрачность.
    private func placement(of tab: String, width: CGFloat) -> Placement {
        let shift = min(width * 0.05, 56)
        // Сторона — по месту вкладки в панели относительно открытой: те,
        // что правее, ждут справа, левее — слева.
        let side: CGFloat = Self.position(tab) > Self.position(shown) ? 1 : -1
        if tab == shown { return Placement() }
        if tab == previous { return Placement(x: side * shift * 0.6, opacity: 0, scale: 0.985) }
        return Placement(x: side * shift, opacity: 0)
    }

    private func switchTo(_ tab: String) {
        if !visited.contains(tab) { visited.append(tab) }
        guard !shown.isEmpty else {
            shown = tab
            active = tab
            return
        }
        guard tab != shown else { return }
        switchTask?.cancel()
        let outgoing = shown
        withAnimation(.smooth(duration: 0.38)) {
            previous = outgoing
            shown = tab
        }
        switchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            active = tab
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { previous = nil }
        }
    }

    private static func position(_ tab: String) -> Int {
        order.firstIndex(of: tab) ?? 0
    }

    @ViewBuilder
    private func section(_ tab: String) -> some View {
        switch tab {
        case "search": SearchScreen()
        case "profile": ProfileScreen()
        case "downloads": DownloadsScreen()
        case "settings": NavigationStack { SettingsScreen() }
        #if DEBUG
        case "catalog": CatalogScreen()
        #endif
        default: HomeScreen()
        }
    }
}


// MARK: - Мини-плеер

/// Свёрнутый плеер — живой кадр в углу окна. Щелчок разворачивает.
private struct MacMiniPlayer: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    private var center: PlayerCenter { model.player }

    var body: some View {
        if let request = center.request {
            ZStack(alignment: .bottomLeading) {
                VideoSurface(model: center.video)
                    .allowsHitTesting(false)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    .opacity(hovering ? 1 : 0.6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    if let label = request.episodeLabel ?? request.voice.map(VoiceIdentity.display) {
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .padding(12)

                if hovering {
                    HStack(spacing: 8) {
                        miniButton(center.video.status == .playing ? "pause.fill" : "play.fill") {
                            center.video.togglePlay()
                        }
                        miniButton("arrow.up.left.and.arrow.down.right") { center.expand() }
                        miniButton("xmark") { center.close() }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
                }
            }
            .frame(width: 340, height: 191)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.12))
            }
            .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
            .contentShape(.rect)
            .onTapGesture(count: 2) { center.expand() }
            .onHover { inside in withAnimation(.easeOut(duration: 0.2)) { hovering = inside } }
        }
    }

    private func miniButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(.ultraThinMaterial, in: .circle)
        }
        .buttonStyle(.plain)
    }
}

/// Ход воспроизведения обрабатывается и в свёрнутом виде: позиция,
/// подготовка следующей серии, переход к ней. Время читает только этот
/// невидимый счётчик — иначе всё окно перерисовывалось бы на каждом тике.
private struct MacPlaybackTicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Color.clear
            .onChange(of: model.player.video.time) { model.player.tick() }
            .onChange(of: model.player.video.status) { model.player.tick() }
    }
}
