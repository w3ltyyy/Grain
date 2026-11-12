import SwiftUI
import GrainCore
import GrainPlayer

/// Окно Grain: боковая панель с разделами, справа — те же экраны, что на
/// iPhone. Плеер разворачивается поверх всего окна, свёрнутый — живёт
/// небольшим окошком в углу и не мешает листать каталог.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @State private var columns = NavigationSplitViewVisibility.all
    /// Навигация: «dock» — плавающая панель внизу окна, «sidebar» —
    /// боковая панель.
    @AppStorage("macNavigation") private var navigation = "dock"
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
    private static let order = ["home", "search", "profile", "downloads", "settings", "catalog"]

    private var center: PlayerCenter { model.player }
    private var playerCoversWindow: Bool { center.isActive && center.mode == .full }

    var body: some View {
        @Bindable var model = model
        ZStack {
            Group {
                if navigation == "sidebar" {
                    NavigationSplitView(columnVisibility: $columns) {
                        MacSidebar()
                            .navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 280)
                    } detail: {
                        content
                    }
                } else {
                    content
                        // Лента уходит под панель, но последняя строка над
                        // ней не прячется.
                        .safeAreaPadding(.bottom, 76)
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 10) {
                                MacUpdateBanner()
                                MacDock()
                            }
                            .padding(.bottom, 18)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                }
            }
            // Под развёрнутым плеером разделы и панель не видны — и для
            // VoiceOver тоже.
            .accessibilityHidden(playerCoversWindow)
            .overlay(alignment: .bottomTrailing) {
                if center.isActive, center.mode == .mini {
                    MacMiniPlayer()
                        .padding(20)
                        // Над нижней панелью, а не поверх неё.
                        .padding(.bottom, navigation == "sidebar" ? 0 : 66)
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

// MARK: - Боковая панель

private struct MacSidebar: View {
    @Environment(AppModel.self) private var model

    private struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
    }

    private var watchItems: [Item] {
        [
            Item(id: "home", title: "Главная", symbol: "play.rectangle.on.rectangle"),
            Item(id: "search", title: "Поиск", symbol: "magnifyingglass"),
        ]
    }

    private var mineItems: [Item] {
        var items = [Item(id: "profile", title: "Профиль и история", symbol: "person.crop.circle")]
        if model.showsDownloadsTab || !model.downloads.records.isEmpty {
            items.append(Item(id: "downloads", title: "Загрузки", symbol: "arrow.down.circle"))
        }
        return items
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Grain")
                        .font(.system(size: 24, weight: .black, design: .rounded))
                    Circle()
                        .fill(Palette.accentGradient)
                        .frame(width: 6, height: 6)
                }
                .padding(.horizontal, 10)

                group("Смотреть", watchItems)
                group("Моё", mineItems)
                row(Item(id: "settings", title: "Настройки", symbol: "gearshape"))
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.never)
        // Свой тёмный фон вместо полупрозрачного системного: панель — часть
        // кинозала, а не окно поверх него.
        .background(Palette.surface.opacity(0.6))
        .background(Palette.ground)
        .safeAreaInset(edge: .bottom) {
            if model.player.isActive {
                MacNowPlaying()
                    .padding(10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.player.isActive)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: model.selectedTab)
    }

    private func group(_ title: String, _ items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            ForEach(items) { row($0) }
        }
    }

    private func row(_ item: Item) -> some View {
        let selected = model.selectedTab == item.id
        return Button {
            model.selectedTab = item.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? Palette.accentSoft : .secondary)
                    .frame(width: 20)
                Text(item.title)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                Spacer(minLength: 0)
                if item.id == "downloads", model.downloads.activeCount > 0 {
                    Text("\(model.downloads.activeCount)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Palette.accent.opacity(0.16))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Palette.accentGradient)
                                .frame(width: 3, height: 16)
                                .offset(x: -1)
                        }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// «Сейчас играет» внизу боковой панели: вернуться к фильму из любого
/// раздела одним щелчком.
private struct MacNowPlaying: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let request = model.player.request {
            Button {
                model.player.expand()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: model.player.video.status == .playing ? "waveform" : "pause.fill")
                        .symbolEffect(.variableColor.iterative, isActive: model.player.video.status == .playing)
                        .foregroundStyle(Palette.accent)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(request.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        Text(request.episodeLabel ?? request.voice ?? "Сейчас играет")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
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
                    if let label = request.episodeLabel ?? request.voice {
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
