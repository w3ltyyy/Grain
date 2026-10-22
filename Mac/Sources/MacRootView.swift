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
    /// Раздел, который въезжает: пока он невидимо стоит за краем и
    /// раскладывается, старый уже уезжает.
    @State private var entering: String?
    /// Раздел, который уезжает.
    @State private var leaving: String?
    /// Разделы, которые уже раскладывались на экране: им пауза перед
    /// въездом короче.
    @State private var settled: Set<String> = []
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
                            MacDock()
                                .padding(.bottom, 18)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                }
            }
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
        // Переход из уведомления или ссылки открывается на главной.
        .onChange(of: model.pendingRoute) { _, route in
            if route != nil { model.selectedTab = "home" }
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
    /// Смена в две фазы. Старый раздел сразу уезжает в сторону следующего
    /// и растворяется; новый в это время невидимо стоит за другим краем и
    /// успевает разложиться — первая раскладка раздела на виду давала
    /// рывок содержимого. Потом новый въезжает пружиной. Масштаба нет:
    /// от него по краям уезжающего экрана проступало чёрное.
    private var content: some View {
        GeometryReader { proxy in
            let shift = min(proxy.size.width * 0.2, 280)
            ZStack {
                ForEach(visited, id: \.self) { tab in
                    let place = placement(of: tab, shift: shift)
                    section(tab)
                        .id("\(tab)-\(model.themeRevision)")
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .environment(\.tabIsActive, tab == shown && entering == nil)
                        .offset(x: place.x)
                        .opacity(place.visible ? 1 : 0)
                        .blur(radius: place.visible ? 0 : 10)
                        .allowsHitTesting(tab == shown && entering == nil)
                        .accessibilityHidden(tab != shown)
                        .zIndex(tab == entering ? 2 : tab == shown ? 1 : 0)
                }
            }
            .clipped()
        }
        // Под разделами — фон кинозала, а не серый фон окна: при сдвиге
        // край экрана не светится.
        .background(GColor.ground)
        .onChange(of: model.selectedTab, initial: true) { _, tab in switchTo(tab) }
        // Название окна — в панели навигации.
        .toolbar(removing: .title)
    }

    /// Где стоит раздел и виден ли он.
    private func placement(of tab: String, shift: CGFloat) -> (x: CGFloat, visible: Bool) {
        let target = entering ?? shown
        let forward = Self.position(target) >= Self.position(leaving ?? shown)
        if tab == entering { return (forward ? shift : -shift, false) }
        if tab == leaving { return (forward ? -shift : shift, false) }
        if tab == shown { return (0, true) }
        return (0, false)
    }

    private func switchTo(_ tab: String) {
        if !visited.contains(tab) { visited.append(tab) }
        guard !shown.isEmpty else {
            shown = tab
            settled.insert(tab)
            return
        }
        guard tab != shown || entering != nil else { return }
        switchTask?.cancel()
        let fresh = !settled.contains(tab)
        let outgoing = entering ?? shown
        switchTask = Task { @MainActor in
            // Новый раздел — за краем, без анимации.
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                entering = tab
                leaving = nil
            }
            // Старый уезжает.
            withAnimation(.easeIn(duration: 0.2)) { leaving = outgoing }
            try? await Task.sleep(for: .milliseconds(fresh ? 170 : 90))
            guard !Task.isCancelled else { return }
            // Новый въезжает.
            withAnimation(.spring(response: 0.46, dampingFraction: 0.88)) {
                shown = tab
                entering = nil
                leaving = nil
            }
            settled.insert(tab)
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
