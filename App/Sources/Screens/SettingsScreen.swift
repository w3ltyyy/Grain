import SwiftUI
import GrainCore
import GrainIndexers

/// Настройки — пульт из плиток.
///
/// Плитка показывает не подпись, а значение: «20 ГБ», кольцо кэша, огонёк
/// связи с индексатором, число связанных устройств. Переключатель — вся
/// плитка: включённую заливает светом. Сложное (индексатор, синхронизация,
/// потолок, хранилище) не уезжает на новый экран, а вырастает в окно прямо
/// из своей плитки и сворачивается обратно в неё.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("heroTrailers") private var heroTrailers = true
    @AppStorage("autoPiP") private var autoPiP = true
    @AppStorage("shareOnWiFi") private var shareOnWiFi = true
    @AppStorage("autoDownloadNext") private var autoDownloadNext = false
    @AppStorage("episodeAlerts") private var episodeAlerts = false
    @AppStorage("macNavigation") private var macNavigation = "dock"

    @State private var health: HealthState = .unknown
    @State private var cacheBytes: Int64?
    @State private var confirmClear = false
    @State private var expanded: Tile?
    @Namespace private var deck

    enum HealthState: Equatable {
        case unknown, checking
        case reachable(String)
        case unreachable
    }

    /// Плитки, которые раскрываются в окно.
    enum Tile: String, Identifiable, CaseIterable {
        case sync, size, indexer, storage, updates, about
        var id: String { rawValue }

        /// Высота окна по содержимому: пустое окно во всю высоту выглядело
        /// недоделанным.
        var idealHeight: CGFloat {
            switch self {
            case .sync: 420
            case .size: 600
            case .indexer: 400
            case .storage: 470
            case .updates: 340
            case .about: 340
            }
        }

        var title: String {
            switch self {
            case .sync: "Синхронизация"
            case .size: "Потолок размера"
            case .indexer: "Индексатор"
            case .storage: "Хранилище"
            case .updates: "Обновления"
            case .about: "О приложении"
            }
        }
    }

    private var columns: Int { GPlatform.isMac ? 4 : 2 }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.xl) {
                    header
                    grid
                }
                .padding(.horizontal, GSpace.gutter)
                .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.s)
                .padding(.bottom, GSpace.xxxl + 40)
                .frame(maxWidth: GPlatform.isMac ? 980 : 640)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .debugScrollable()
            .allowsHitTesting(expanded == nil)

            if let expanded {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)
                panel(expanded)
                    .zIndex(1)
            }
        }
        .background(GColor.ground)
        .navigationTitle("")
        .inlineNavigationTitle()
        .task { cacheBytes = await model.cacheSize() }
        .onChange(of: model.indexerAddress) { health = .unknown }
        .onChange(of: model.indexerKey) { health = .unknown }
        .sensoryFeedback(.selection, trigger: model.themeRevision)
        .sensoryFeedback(.impact(weight: .light), trigger: expanded)
        .confirmationDialog("Очистить кэш?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) {
                Task {
                    cacheBytes = nil
                    await model.clearCache()
                    cacheBytes = await model.cacheSize()
                }
            }
        } message: {
            Text("Раздачи, которые сейчас в работе, придётся набирать заново.")
        }
        #if DEBUG && os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .debugSettingsTile)) { note in
            withAnimation(Self.grow) { expanded = (note.object as? String).flatMap(Tile.init(rawValue:)) }
        }
        #endif
    }

    /// Пружина раскрытия: быстро вырастает, мягко садится.
    static let grow = Animation.spring(response: 0.46, dampingFraction: 0.84)

    private func open(_ tile: Tile) { withAnimation(Self.grow) { expanded = tile } }
    private func close() { withAnimation(Self.grow) { expanded = nil } }

    // MARK: - Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            Text("Настройки")
                .font(.system(size: GPlatform.isMac ? 40 : 34, weight: .bold))
                .tracking(-1)
                .foregroundStyle(GColor.textPrimary)
            // Строка состояния вместо подзаголовка: что сейчас происходит.
            HStack(spacing: GSpace.s) {
                StatusDot(state: health == .unreachable ? .warning : .ok)
                Text(statusLine)
                    .font(.gCallout)
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
        }
        .padding(.leading, GSpace.xs)
    }

    private var statusLine: String {
        var parts = ["Grain \(Bundle.main.marketingVersion)"]
        if model.sync.isLinked {
            let others = model.sync.otherDevices.count
            parts.append(others == 0 ? "связка ждёт устройство" : "связано \(others + 1) \(Plural.form(others + 1, "устройство", "устройства", "устройств"))")
        } else if model.sync.isEnabled {
            parts.append("синхронизация через папку")
        }
        if let cacheBytes { parts.append("кэш \(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Сетка

    @ViewBuilder
    private var grid: some View {
        @Bindable var model = model
        Grid(horizontalSpacing: GSpace.m, verticalSpacing: GSpace.m) {
            if GPlatform.isMac {
                GridRow {
                    syncTile.gridCellColumns(2)
                    sizeTile
                    indexerTile
                }
                GridRow {
                    themeTile.gridCellColumns(2)
                    accentTile.gridCellColumns(2)
                }
                GridRow {
                    toggle("Делиться на Wi‑Fi", "arrow.up.arrow.down", $shareOnWiFi, note: "Ускоряет раздачи") {
                        model.engineSettingsChanged()
                    }
                    toggle("Следующая серия заранее", "arrow.down.to.line", $autoDownloadNext, note: "Только по Wi‑Fi")
                    toggle("Трейлеры в афише", "play.rectangle", $heroTrailers, note: "Без звука")
                    toggle("Новые серии", "bell", $episodeAlerts, note: "Уведомления") { enableAlerts() }
                }
                GridRow {
                    toggle("Экранки", "video", $model.preferences.allowScreeners, note: "Запись из кинозала")
                    navigationTile.gridCellColumns(2)
                    storageTile
                }
                GridRow {
                    updatesTile.gridCellColumns(2)
                    aboutTile.gridCellColumns(2)
                }
            } else {
                GridRow { syncTile.gridCellColumns(2) }
                GridRow {
                    sizeTile
                    indexerTile
                }
                GridRow { themeTile.gridCellColumns(2) }
                GridRow { accentTile.gridCellColumns(2) }
                GridRow {
                    toggle("Делиться на Wi‑Fi", "arrow.up.arrow.down", $shareOnWiFi, note: "Ускоряет раздачи") {
                        model.engineSettingsChanged()
                    }
                    toggle("Следующая серия заранее", "arrow.down.to.line", $autoDownloadNext, note: "Только по Wi‑Fi")
                }
                GridRow {
                    toggle("Окошко при выходе", "pip", $autoPiP, note: "Картинка в картинке")
                    toggle("Трейлеры в афише", "play.rectangle", $heroTrailers, note: "Без звука")
                }
                GridRow {
                    toggle("Новые серии", "bell", $episodeAlerts, note: "Уведомления") { enableAlerts() }
                    toggle("Экранки", "video", $model.preferences.allowScreeners, note: "Запись из кинозала")
                }
                GridRow {
                    storageTile
                    aboutTile
                }
            }
        }
    }

    private func enableAlerts() {
        if episodeAlerts { Task { await EpisodeAlerts.enable(model: model) } }
    }

    // MARK: - Плитки

    private var syncTile: some View {
        let sync = model.sync
        let others = sync.otherDevices
        return DeckTile(tile: .sync, expanded: expanded, namespace: deck, action: { open(.sync) }) {
            VStack(alignment: .leading, spacing: 0) {
                TileEyebrow("Синхронизация", symbol: "arrow.triangle.2.circlepath")
                Spacer(minLength: GSpace.l)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sync.isLinked ? (others.isEmpty ? "Ждёт устройство" : "\(others.count + 1) \(Plural.form(others.count + 1, "устройство", "устройства", "устройств"))")
                             : sync.isEnabled ? "Через папку" : "Не связано")
                            .font(.system(size: 24, weight: .semibold))
                            .tracking(-0.5)
                            .foregroundStyle(GColor.textPrimary)
                        Text(sync.isLinked ? (others.isEmpty ? "Покажите код на другом" : others.joined(separator: ", "))
                             : "Свяжите Mac и iPhone по QR")
                            .font(.gCaption)
                            .foregroundStyle(GColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: GSpace.s)
                    DeviceGlyphs(count: sync.isLinked ? others.count + 1 : 1, linked: sync.isLinked)
                }
            }
        }
        .frame(minHeight: 148, maxHeight: .infinity)
    }

    private var sizeTile: some View {
        let label = SizeBudget.label(for: model.preferences.maxSizeBytes)
        let parts = label.split(separator: " ")
        return DeckTile(tile: .size, expanded: expanded, namespace: deck, action: { open(.size) }) {
            VStack(alignment: .leading, spacing: 0) {
                TileEyebrow("Потолок", symbol: "externaldrive")
                Spacer(minLength: GSpace.s)
                if parts.count == 2, let number = parts.first {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(number)
                            .font(.system(size: 46, weight: .light).monospacedDigit())
                            .tracking(-1.5)
                            .contentTransition(.numericText())
                        Text(parts[1])
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(GColor.textSecondary)
                    }
                    .foregroundStyle(GColor.textPrimary)
                } else {
                    Text("∞")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(GColor.textPrimary)
                }
                Text("на раздачу")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
            }
        }
        .frame(minHeight: 148, maxHeight: .infinity)
    }

    private var indexerTile: some View {
        let host = URL(string: model.indexerAddress)?.host ?? model.indexerAddress
        return DeckTile(tile: .indexer, expanded: expanded, namespace: deck, action: { open(.indexer) }) {
            VStack(alignment: .leading, spacing: 0) {
                TileEyebrow("Раздачи из", symbol: "antenna.radiowaves.left.and.right")
                Spacer(minLength: GSpace.s)
                HStack(spacing: GSpace.s) {
                    StatusDot(state: { switch health {
                        case .unreachable: .warning
                        case .reachable: .ok
                        default: .idle
                    } }(), pulsing: health == .checking)
                    Text(host.isEmpty ? "не задан" : host)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text("+ запасные серверы")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
                    .padding(.top, 4)
            }
        }
        .frame(minHeight: 148, maxHeight: .infinity)
        .task { if health == .unknown { await check() } }
    }

    private var storageTile: some View {
        DeckTile(tile: .storage, expanded: expanded, namespace: deck, action: { open(.storage) }) {
            HStack(spacing: GSpace.m) {
                VStack(alignment: .leading, spacing: 0) {
                    TileEyebrow("Кэш", symbol: "internaldrive")
                    Spacer(minLength: GSpace.s)
                    Text(cacheBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        .foregroundStyle(GColor.textPrimary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("движка")
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                }
                Spacer(minLength: 0)
                CacheRing(fraction: cacheFraction)
                    .frame(width: 44, height: 44)
            }
        }
        .frame(minHeight: 124, maxHeight: .infinity)
    }

    /// Заполненность кэша относительно его потолка (1 ГБ на Mac, 384 МБ на iPhone).
    private var cacheFraction: Double {
        guard let cacheBytes else { return 0 }
        let limit: Double = GPlatform.isMac ? 1_073_741_824 : 402_653_184
        return min(1, Double(cacheBytes) / limit)
    }

    private var aboutTile: some View {
        DeckTile(tile: .about, expanded: expanded, namespace: deck, action: { open(.about) }) {
            VStack(alignment: .leading, spacing: 0) {
                TileEyebrow("Grain", symbol: "info.circle")
                Spacer(minLength: GSpace.s)
                Text(Bundle.main.marketingVersion)
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .foregroundStyle(GColor.textPrimary)
                Text("и отчёт об ошибке")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 124, maxHeight: .infinity)
    }

    @ViewBuilder
    private var updatesTile: some View {
        #if os(macOS)
        UpdatesTile(expanded: expanded, namespace: deck) { open(.updates) }
            .frame(minHeight: 124, maxHeight: .infinity)
        #else
        EmptyView()
        #endif
    }

    /// Тема — три окошка приложения в миниатюре, выбранное приподнято.
    private var themeTile: some View {
        StaticTile {
            VStack(alignment: .leading, spacing: GSpace.m) {
                TileEyebrow("Тема", symbol: "circle.lefthalf.filled")
                HStack(spacing: GSpace.m) {
                    ForEach([Appearance.dark, .light, .system], id: \.self) { option in
                        Button {
                            withAnimation(GMotion.spring) { appearance = option }
                        } label: {
                            ThemePreview(option: option, selected: appearance == option)
                        }
                        .buttonStyle(.pressable(scale: 0.95))
                        .accessibilityLabel(themeName(option))
                        .accessibilityAddTraits(appearance == option ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func themeName(_ option: Appearance) -> String {
        switch option {
        case .dark: "Тёмная"
        case .light: "Светлая"
        case .system: "Как в системе"
        }
    }

    /// Акцент — шары цвета на одной линии; выбранный крупнее, имя рядом.
    private var accentTile: some View {
        StaticTile {
            VStack(alignment: .leading, spacing: GSpace.m) {
                HStack {
                    TileEyebrow("Акцент", symbol: "drop")
                    Spacer()
                    Text(AccentTheme.current.name)
                        .font(.gCaption.weight(.medium))
                        .foregroundStyle(GColor.textSecondary)
                        .contentTransition(.opacity)
                }
                HStack(spacing: 0) {
                    ForEach(AccentTheme.allCases) { theme in
                        Button {
                            withAnimation(Motion.spring) { model.selectTheme(theme) }
                        } label: {
                            AccentSwatch(theme: theme, selected: theme == AccentTheme.current)
                        }
                        .buttonStyle(.pressable(scale: 0.88))
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(theme.name)
                        .help(theme.name)
                    }
                }
                Text("Только прогресс и выбранное — цвет дают кадры")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
            }
        }
    }

    /// Навигация Mac — две миниатюры окна: панель снизу или сбоку.
    private var navigationTile: some View {
        StaticTile {
            VStack(alignment: .leading, spacing: GSpace.m) {
                TileEyebrow("Навигация", symbol: "dock.rectangle")
                HStack(spacing: GSpace.m) {
                    ForEach(["dock", "sidebar"], id: \.self) { option in
                        Button {
                            withAnimation(GMotion.spring) { macNavigation = option }
                        } label: {
                            NavigationPreview(sidebar: option == "sidebar", selected: macNavigation == option)
                        }
                        .buttonStyle(.pressable(scale: 0.95))
                        .accessibilityLabel(option == "dock" ? "Панель снизу" : "Боковая панель")
                    }
                }
            }
        }
    }

    private func toggle(_ title: String, _ symbol: String, _ isOn: Binding<Bool>, note: String,
                        changed: @escaping () -> Void = {}) -> some View {
        ToggleTile(title: title, symbol: symbol, note: note, isOn: isOn, changed: changed)
            .frame(minHeight: 124, maxHeight: .infinity)
    }

    // MARK: - Окно из плитки

    private func panel(_ tile: Tile) -> some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - (GPlatform.isMac ? 120 : 16), GPlatform.isMac ? 620 : .infinity)
            // На Mac снизу место под панель навигации.
            let room = proxy.size.height - (GPlatform.isMac ? 150 : 16)
            let height = min(room, tile.idealHeight)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tile.title)
                        .font(.system(size: 28, weight: .bold))
                        .tracking(-0.7)
                        .foregroundStyle(GColor.textPrimary)
                    Spacer()
                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(GColor.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(GColor.raised, in: .circle)
                    }
                    .buttonStyle(.pressable(scale: 0.9))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Закрыть")
                }
                .padding(.horizontal, GSpace.xl)
                .padding(.top, GSpace.xl)
                .padding(.bottom, GSpace.l)

                ScrollView {
                    panelContent(tile)
                        .padding(.horizontal, GSpace.xl)
                        .padding(.bottom, GSpace.xl)
                }
                .scrollIndicators(.hidden)
            }
            // Содержимое проявляется, когда окно уже почти выросло.
            .modifier(DelayedReveal())
            .frame(width: width, height: height)
            .background {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(GColor.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(GColor.hairlineStrong)
                    }
                    .matchedGeometryEffect(id: tile, in: deck)
                    .shadow(color: .black.opacity(0.45), radius: 40, y: 16)
            }
            // На Mac снизу панель навигации — окно чуть выше середины.
            .padding(.bottom, GPlatform.isMac ? 70 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if os(iOS)
            .gesture(DragGesture().onEnded { value in
                if value.translation.height > 120 { close() }
            })
            #endif
        }
    }

    @ViewBuilder
    private func panelContent(_ tile: Tile) -> some View {
        switch tile {
        case .sync:
            SyncSettings()
        case .size:
            SizePicker(selection: Binding(
                get: { model.preferences.maxSizeBytes },
                set: { model.preferences.maxSizeBytes = $0 }
            ))
        case .indexer:
            indexerPanel
        case .storage:
            storagePanel
        case .updates:
            #if os(macOS)
            MacUpdateSettings()
            #else
            EmptyView()
            #endif
        case .about:
            GListGroup(nil, footer: "Отчёт — один файл: устройство, настройки без ключей и журнал за последний час.") {
                GListRow("Версия", symbol: "info.circle") { value(Bundle.main.shortVersion) }
                GListRow("Движок", symbol: "gearshape.2") { value("TorrServer MatriX.145") }
                BugReportRow()
            }
        }
    }

    private var indexerPanel: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: GSpace.l) {
            Text("Сервер, совместимый с JacRed. Если он не ответит, Grain сам спросит запасные — tracker.example, tracker.example — и базу Rutor в движке.")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            GTextField("Адрес", text: $model.indexerAddress, symbol: "link")
                .urlEntry()
            SecureField("Ключ доступа, если нужен", text: $model.indexerKey)
                .textFieldStyle(.plain)
                .font(.gBody)
                .padding(.horizontal, GSpace.m)
                .frame(height: GPlatform.isMac ? 38 : 44)
                .background(GColor.raised, in: .rect(cornerRadius: GRadius.m, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: GRadius.m, style: .continuous).strokeBorder(GColor.hairline) }
            HStack(spacing: GSpace.m) {
                GButton("Проверить", symbol: "antenna.radiowaves.left.and.right", variant: .secondary,
                        size: .small, isLoading: health == .checking) {
                    Task { await check() }
                }
                healthLabel
                Spacer(minLength: 0)
            }
        }
    }

    private var storagePanel: some View {
        VStack(spacing: GSpace.xl) {
            ZStack {
                CacheRing(fraction: cacheFraction, lineWidth: 10)
                    .frame(width: 170, height: 170)
                VStack(spacing: 2) {
                    Text(cacheBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        .font(.system(size: 30, weight: .semibold).monospacedDigit())
                        .foregroundStyle(GColor.textPrimary)
                        .contentTransition(.numericText())
                    Text("кэш движка")
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                }
            }
            .padding(.top, GSpace.l)
            Text("Куски раздач, которые движок держит для быстрого старта и перемотки. Кэш сам освобождается, когда раздача закрыта.")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            GButton("Очистить кэш", symbol: "trash", variant: .destructive) { confirmClear = true }
                .disabled(cacheBytes == 0)
        }
        .frame(maxWidth: .infinity)
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.gCallout).foregroundStyle(GColor.textSecondary)
    }

    @ViewBuilder
    private var healthLabel: some View {
        switch health {
        case .unknown, .checking:
            EmptyView()
        case .reachable(let detail):
            GBadge(detail, symbol: "checkmark", tone: .positive)
        case .unreachable:
            GBadge("Недоступен", symbol: "xmark", tone: .warning)
        }
    }

    private func check() async {
        health = .checking
        let result = await model.indexer.health()
        guard result.isReachable else {
            health = .unreachable
            return
        }
        if let updated = result.databaseUpdatedAt {
            health = .reachable("база от \(updated.prefix(10))")
        } else {
            health = .reachable(result.version.map { "версия \($0.prefix(12))" } ?? "доступен")
        }
    }
}

#if DEBUG && os(macOS)
extension Notification.Name {
    static let debugSettingsTile = Notification.Name("Grain.debugSettingsTile")
}
#endif

// MARK: - Плитки

private let tileRadius: CGFloat = 26

/// Плитка, которая раскрывается в окно. Её фон — общий с окном: при
/// раскрытии он растёт из плитки, при закрытии садится обратно.
private struct DeckTile<Content: View>: View {
    let tile: SettingsScreen.Tile
    let expanded: SettingsScreen.Tile?
    let namespace: Namespace.ID
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .padding(GSpace.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(GColor.textTertiary)
                        .padding(GSpace.l)
                        .opacity(hovering ? 1 : 0.55)
                }
                .background {
                    if expanded != tile {
                        RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                            .fill(hovering ? GColor.raised : GColor.surface)
                            .overlay {
                                RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                                    .strokeBorder(hovering ? GColor.hairlineStrong : GColor.hairline)
                            }
                            .matchedGeometryEffect(id: tile, in: namespace)
                    }
                }
                .contentShape(.rect(cornerRadius: tileRadius, style: .continuous))
        }
        .buttonStyle(.pressable(scale: 0.97))
        .opacity(expanded == tile ? 0 : 1)
        .onHover { hovering = $0 }
        .animation(GMotion.fade, value: hovering)
        .accessibilityLabel(tile.title)
        .accessibilityHint("Открыть")
    }
}

/// Содержимое окна проявляется с задержкой — когда фон почти дорос из
/// плитки. Иначе текст на миг висел поверх сетки.
private struct DelayedReveal: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.97, anchor: .top)
            .onAppear {
                withAnimation(.easeOut(duration: 0.22).delay(0.24)) { shown = true }
            }
    }
}

/// Плитка без раскрытия — для того, что выбирается прямо в ней.
private struct StaticTile<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(GSpace.l)
            // Плитки строки — одной высоты: растягиваемся до самой высокой.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(GColor.surface, in: .rect(cornerRadius: tileRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: tileRadius, style: .continuous).strokeBorder(GColor.hairline) }
    }
}

/// Подпись плитки: значок и капслок.
private struct TileEyebrow: View {
    let text: String
    let symbol: String

    init(_ text: String, symbol: String) {
        self.text = text
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
            Text(text).gEyebrowStyle()
        }
        .foregroundStyle(GColor.textTertiary)
    }
}

/// Переключатель во всю плитку. Включённую заливает светом слева направо,
/// значок становится сплошным, внизу — живая капсула вместо тумблера.
private struct ToggleTile: View {
    let title: String
    let symbol: String
    let note: String
    @Binding var isOn: Bool
    let changed: () -> Void

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { isOn.toggle() }
            changed()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .medium))
                        .symbolVariant(isOn ? .fill : .none)
                        .symbolEffect(.bounce, value: isOn)
                        .foregroundStyle(isOn ? GColor.onPrimary : GColor.textSecondary)
                    Spacer()
                    Pill(isOn: isOn)
                }
                Spacer(minLength: GSpace.s)
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(isOn ? GColor.onPrimary : GColor.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(note)
                    .font(.gCaption)
                    .foregroundStyle(isOn ? GColor.onPrimary.opacity(0.6) : GColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(GSpace.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: tileRadius, style: .continuous).fill(GColor.surface)
                    // Заливка света растёт слева — включение видно движением.
                    GeometryReader { proxy in
                        RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                            .fill(GColor.primaryFill)
                            .frame(width: isOn ? proxy.size.width : 0)
                    }
                }
                .clipShape(.rect(cornerRadius: tileRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                        .strokeBorder(isOn ? .clear : GColor.hairline)
                }
            }
            .contentShape(.rect(cornerRadius: tileRadius, style: .continuous))
        }
        .buttonStyle(.pressable(scale: 0.96))
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "Включено" : "Выключено")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Капсула-индикатор: точка едет вправо, когда включено.
private struct Pill: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? GColor.onPrimary.opacity(0.18) : GColor.raised)
            .frame(width: 30, height: 18)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(isOn ? GColor.onPrimary : GColor.textTertiary)
                    .frame(width: 12, height: 12)
                    .padding(3)
            }
    }
}

/// Огонёк состояния. Пульсирует, пока идёт проверка.
private struct StatusDot: View {
    enum State { case ok, warning, idle }
    let state: State
    var pulsing = false
    @SwiftUI.State private var pulse = false

    var body: some View {
        let color: Color = switch state {
        case .ok: GColor.positive
        case .warning: GColor.warning
        case .idle: GColor.textTertiary
        }
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .background {
                Circle().fill(color.opacity(0.35)).frame(width: 15, height: 15)
                    .scaleEffect(pulse ? 1.2 : 0.6)
                    .opacity(pulse ? 0 : 1)
            }
            .looping($pulse, .easeOut(duration: 1.4).repeatForever(autoreverses: false))
    }
}

/// Устройства пространства — значки, связанные линией.
private struct DeviceGlyphs: View {
    let count: Int
    let linked: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<min(max(count, 1), 4), id: \.self) { index in
                if index > 0 {
                    Rectangle()
                        .fill(linked ? GColor.textTertiary : GColor.hairline)
                        .frame(width: 14, height: 1)
                }
                Image(systemName: index % 2 == 0 ? "laptopcomputer" : "iphone")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(linked ? GColor.textPrimary : GColor.textTertiary)
                    .frame(width: 34, height: 34)
                    .background(GColor.raised, in: .circle)
                    .overlay { Circle().strokeBorder(GColor.hairline) }
            }
        }
    }
}

/// Кольцо заполнения кэша.
private struct CacheRing: View {
    let fraction: Double
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(GColor.raised, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(GColor.textPrimary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.8, dampingFraction: 0.85), value: fraction)
        }
    }
}

/// Миниатюра окна в тёмной, светлой или системной теме.
private struct ThemePreview: View {
    let option: Appearance
    let selected: Bool

    var body: some View {
        VStack(spacing: GSpace.s) {
            ZStack {
                switch option {
                case .dark: window(dark: true)
                case .light: window(dark: false)
                case .system:
                    ZStack {
                        window(dark: false)
                        window(dark: true).mask(alignment: .leading) {
                            GeometryReader { proxy in Rectangle().frame(width: proxy.size.width / 2) }
                        }
                    }
                }
            }
            .frame(height: 74)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? GColor.textPrimary : GColor.hairline, lineWidth: selected ? 2 : 1)
            }
            .scaleEffect(selected ? 1 : 0.94)
            .offset(y: selected ? -2 : 0)
            Text(name)
                .font(.gCaption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? GColor.textPrimary : GColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var name: String {
        switch option {
        case .dark: "Тёмная"
        case .light: "Светлая"
        case .system: "Системная"
        }
    }

    /// Окошко: кадр сверху, две строки текста, полоска постеров.
    private func window(dark: Bool) -> some View {
        let ground = dark ? Color(white: 0.04) : Color(white: 0.97)
        let ink = dark ? Color.white : Color.black
        return ZStack(alignment: .topLeading) {
            ground
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.35), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
                    .frame(height: 26)
                Capsule().fill(ink.opacity(0.8)).frame(width: 34, height: 4)
                Capsule().fill(ink.opacity(0.3)).frame(width: 22, height: 3)
                HStack(spacing: 3) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.14)).frame(height: 12)
                    }
                }
            }
            .padding(7)
        }
    }
}

/// Миниатюра окна Mac: панель снизу или боковая.
private struct NavigationPreview: View {
    let sidebar: Bool
    let selected: Bool

    var body: some View {
        VStack(spacing: GSpace.s) {
            ZStack {
                Color(white: 0.06)
                if sidebar {
                    HStack(spacing: 0) {
                        Rectangle().fill(Color(white: 0.14)).frame(width: 22)
                        Spacer()
                    }
                } else {
                    VStack {
                        Spacer()
                        Capsule().fill(Color(white: 0.2)).frame(width: 46, height: 8).padding(.bottom, 6)
                    }
                }
            }
            .frame(height: 62)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? GColor.textPrimary : GColor.hairline, lineWidth: selected ? 2 : 1)
            }
            .scaleEffect(selected ? 1 : 0.94)
            Text(sidebar ? "Сбоку" : "Снизу")
                .font(.gCaption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? GColor.textPrimary : GColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Потолок размера — крупные строки с тем, что в него помещается.
private struct SizePicker: View {
    @Binding var selection: Int64?

    var body: some View {
        VStack(spacing: GSpace.s) {
            Text("Раздачи крупнее уходят в конец списка. На телефоне сорокагигабайтный ремукс не прокачается.")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, GSpace.s)
            ForEach(SizeBudget.allCases) { budget in
                let selected = budget.bytes == selection
                Button {
                    withAnimation(GMotion.spring) { selection = budget.bytes }
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(budget.label)
                            .font(.system(size: 19, weight: selected ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(GColor.textPrimary)
                        Spacer()
                        Text(budget.fits)
                            .font(.gCaption)
                            .foregroundStyle(GColor.textTertiary)
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(GColor.textPrimary)
                            .opacity(selected ? 1 : 0)
                            .frame(width: 22)
                    }
                    .padding(.horizontal, GSpace.l)
                    .frame(height: 54)
                    .background {
                        RoundedRectangle(cornerRadius: GRadius.xl, style: .continuous)
                            .fill(selected ? GColor.raised : .clear)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: GRadius.xl, style: .continuous)
                            .strokeBorder(selected ? GColor.hairlineStrong : GColor.hairline)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable(scale: 0.98))
            }
        }
    }
}

#if os(macOS)
/// Плитка обновлений Mac: версия и состояние проверки.
private struct UpdatesTile: View {
    let expanded: SettingsScreen.Tile?
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var updater = MacUpdater.shared

    var body: some View {
        DeckTile(tile: .updates, expanded: expanded, namespace: namespace, action: action) {
            VStack(alignment: .leading, spacing: 0) {
                TileEyebrow("Обновления", symbol: "arrow.down.circle")
                Spacer(minLength: GSpace.s)
                Text(status)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                Text("Сейчас \(MacUpdater.currentVersion)")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
            }
        }
    }

    private var status: String {
        switch updater.state {
        case .available(let version, _): "Доступна \(version)"
        case .downloading: "Скачивается…"
        case .installing: "Устанавливается…"
        case .checking: "Проверяем…"
        case .failed: "Не удалось проверить"
        case .upToDate, .idle: "Последняя версия"
        }
    }
}
#endif

/// Варианты потолка размера раздачи.
private enum SizeBudget: CaseIterable, Identifiable {
    case gb3, gb5, gb10, gb20, gb40, gb80, unlimited

    var id: Self { self }

    var bytes: Int64? {
        switch self {
        case .gb3: 3_000_000_000
        case .gb5: 5_000_000_000
        case .gb10: 10_000_000_000
        case .gb20: 20_000_000_000
        case .gb40: 40_000_000_000
        case .gb80: 80_000_000_000
        case .unlimited: nil
        }
    }

    var label: String {
        guard let bytes else { return "Без ограничения" }
        return "\(bytes / 1_000_000_000) ГБ"
    }

    /// Что помещается в такой потолок — чтобы выбор был понятен.
    var fits: String {
        switch self {
        case .gb3: "сжатый 720p"
        case .gb5: "Full HD сериалы"
        case .gb10: "Full HD фильмы"
        case .gb20: "почти любой Full HD"
        case .gb40: "4K WEB-DL"
        case .gb80: "ремуксы"
        case .unlimited: "всё подряд"
        }
    }

    static func label(for bytes: Int64?) -> String {
        allCases.first { $0.bytes == bytes }?.label ?? bytes.map { "\($0 / 1_000_000_000) ГБ" } ?? "Без ограничения"
    }
}

private extension Bundle {
    var marketingVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var shortVersion: String {
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(marketingVersion) (\(build))"
    }
}

/// Кружок цвета: заливка градиентом темы, выбранный — в кольце.
private struct AccentSwatch: View {
    let theme: AccentTheme
    let selected: Bool

    var body: some View {
        let hex = theme.hex
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [Color(light: hex.light, dark: hex.dark), Color(light: hex.lightSoft, dark: hex.darkSoft)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .frame(width: selected ? 34 : 28, height: selected ? 34 : 28)
            if selected {
                Circle()
                    .strokeBorder(Color(light: hex.light, dark: hex.dark), lineWidth: 2)
                    .frame(width: 44, height: 44)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(theme.darkTextOnDark ? Color(light: 0xFFFFFF, dark: 0x0B0A0F) : .white)
            }
        }
        .frame(width: 44, height: 44)
    }
}
