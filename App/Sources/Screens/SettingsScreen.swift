import SwiftUI
import GrainCore
import GrainIndexers

/// Настройки.
///
/// Здесь то, что задаётся один раз, а не на каждый фильм: порядок
/// предпочтений озвучки, потолок размера, источник раздач.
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

    private enum HealthState: Equatable {
        case unknown, checking
        case reachable(String)
        case unreachable
    }

    /// Раздел настроек. На Mac — пункт списка слева, на iPhone — группа
    /// в общей ленте.
    enum Pane: String, CaseIterable, Identifiable {
        case releases, indexer, sync, appearance, network, player, home, storage, updates, about

        var id: String { rawValue }

        /// Обновления есть только у Mac-версии: на iPhone приложение ставится заново.
        static var shown: [Pane] { GPlatform.isMac ? allCases : allCases.filter { $0 != .updates } }

        var title: String {
            switch self {
            case .releases: "Раздачи"
            case .indexer: "Индексатор"
            case .sync: "Синхронизация"
            case .appearance: "Оформление"
            case .network: "Загрузка"
            case .player: "Плеер"
            case .home: "Главная и уведомления"
            case .storage: "Хранилище"
            case .updates: "Обновления"
            case .about: "О приложении"
            }
        }

        var symbol: String {
            switch self {
            case .releases: "film.stack"
            case .indexer: "antenna.radiowaves.left.and.right"
            case .sync: "icloud"
            case .appearance: "paintbrush"
            case .network: "arrow.up.arrow.down"
            case .player: "play.rectangle"
            case .home: "bell"
            case .storage: "internaldrive"
            case .updates: "arrow.down.circle"
            case .about: "info.circle"
            }
        }

        var subtitle: String {
            switch self {
            case .releases: "Какие раздачи предлагать первыми"
            case .indexer: "Откуда приложение берёт раздачи"
            case .sync: "История и списки на всех устройствах"
            case .appearance: "Тема, акцент и навигация"
            case .network: "Как Grain обменивается данными"
            case .player: "Поведение плеера"
            case .home: "Афиша и напоминания о сериях"
            case .storage: "Место, которое занимает движок"
            case .updates: "Новые версии с GitHub"
            case .about: "Версия и движок"
            }
        }
    }

    @State private var pane: Pane = .releases
    @State private var paneForward = true
    @Namespace private var paneHighlight

    var body: some View {
        Group {
            if GPlatform.isMac {
                macLayout
            } else {
                phoneLayout
            }
        }
        .background(GColor.ground)
        .navigationTitle("")
        .inlineNavigationTitle()
        .task { cacheBytes = await model.cacheSize() }
        .onChange(of: model.indexerAddress) { health = .unknown }
        .onChange(of: model.indexerKey) { health = .unknown }
        .sensoryFeedback(.selection, trigger: model.themeRevision)
        .confirmationDialog(
            "Очистить кэш?",
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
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
    }

    // MARK: - iPhone: одна лента

    private var phoneLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                header
                ForEach(Pane.shown) { pane in
                    paneContent(pane)
                }
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.bottom, GSpace.xxxl)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .debugScrollable()
    }

    // MARK: - Mac: список разделов и раздел

    /// Как в системных настройках: слева разделы, справа выбранный. Всё
    /// по центру окна, а не прилипшим к левому краю.
    private var macLayout: some View {
        HStack(alignment: .top, spacing: GSpace.xxl) {
            VStack(alignment: .leading, spacing: GSpace.l) {
                header
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Pane.shown) { item in
                        paneButton(item)
                    }
                }
            }
            .frame(width: 236, alignment: .leading)

            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.l) {
                    VStack(alignment: .leading, spacing: GSpace.xs) {
                        Text(pane.title)
                            .font(.system(size: 22, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(GColor.textPrimary)
                        Text(pane.subtitle)
                            .font(.gCallout)
                            .foregroundStyle(GColor.textSecondary)
                    }
                    paneContent(pane)
                }
                .padding(.top, GSpace.xxl + 2)
                .padding(.bottom, GSpace.xxxl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(pane)
                .transition(.asymmetric(
                    insertion: .offset(y: paneForward ? 18 : -18).combined(with: .opacity),
                    removal: .opacity
                ))
            }
            .scrollIndicators(.hidden)
            .debugScrollable()
            .frame(maxWidth: 620)
        }
        .padding(.horizontal, GSpace.xxl)
        .frame(maxWidth: 940)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.smooth(duration: 0.35), value: pane)
    }

    private func paneButton(_ item: Pane) -> some View {
        let selected = item == pane
        return Button {
            paneForward = (Pane.shown.firstIndex(of: item) ?? 0) > (Pane.shown.firstIndex(of: pane) ?? 0)
            pane = item
        } label: {
            HStack(spacing: GSpace.m) {
                Image(systemName: item.symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? GColor.textPrimary : GColor.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(selected ? GColor.elevated : GColor.raised, in: .rect(cornerRadius: 7, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(GColor.hairline) }
                Text(item.title)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? GColor.textPrimary : GColor.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, GSpace.s)
            .padding(.vertical, 6)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                        .fill(GColor.surface)
                        .overlay {
                            RoundedRectangle(cornerRadius: GRadius.m, style: .continuous).strokeBorder(GColor.hairline)
                        }
                        .matchedGeometryEffect(id: "pane", in: paneHighlight)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Содержимое раздела. На iPhone у групп свои подписи прописными, на
    /// Mac название раздела уже стоит крупно сверху.
    @ViewBuilder
    private func paneContent(_ pane: Pane) -> some View {
        @Bindable var model = model
        let label: (String) -> String? = { GPlatform.isMac ? nil : $0 }
        switch pane {
        case .releases: releases
        case .indexer: indexer
        case .sync: SyncSettings()
        case .appearance: appearanceGroup
        case .network:
            GListGroup(label("Загрузка"), footer: "На Wi‑Fi приложение немного отдаёт другим (до 384 КБ/с): пиры охотнее делятся в ответ, и слабые раздачи грузятся заметно быстрее. В сотовой сети отдачи нет никогда. Выключение применится, когда ничего не играет.") {
                GListRow("Делиться на Wi‑Fi", symbol: "arrow.up.arrow.down") {
                    Toggle("", isOn: $shareOnWiFi).toggleStyle(.grain).labelsHidden()
                        .onChange(of: shareOnWiFi) { model.engineSettingsChanged() }
                }
            }
            GListGroup(label("Следующая серия"), footer: "Пока идёт серия, следующая скачивается в «Загрузки» целиком — только по Wi‑Fi. Включится без буфера и даже без интернета. Скачанное удаляется в «Загрузках».") {
                GListRow("Скачивать заранее", symbol: "arrow.down.to.line.circle") {
                    Toggle("", isOn: $autoDownloadNext).toggleStyle(.grain).labelsHidden()
                }
            }
        case .player:
            GListGroup(label("Плеер"), footer: "Свернули приложение — видео продолжается в окошке поверх других, и следующая серия включится прямо в нём. Применяется со следующего видео.") {
                GListRow("Окошко при выходе из приложения", symbol: "pip") {
                    Toggle("", isOn: $autoPiP).toggleStyle(.grain).labelsHidden()
                }
            }
        case .home:
            GListGroup(label("Главная и уведомления"), footer: "Трейлеры идут без звука и только если YouTube доступен. О новых сериях — для сериалов из истории и «Буду смотреть».") {
                GListRow("Трейлеры в афише", symbol: "play.rectangle") {
                    Toggle("", isOn: $heroTrailers).toggleStyle(.grain).labelsHidden()
                }
                GListRow("Уведомлять о новых сериях", symbol: "bell") {
                    Toggle("", isOn: $episodeAlerts).toggleStyle(.grain).labelsHidden()
                        .onChange(of: episodeAlerts) { _, enabled in
                            if enabled { Task { await EpisodeAlerts.enable(model: model) } }
                        }
                }
            }
        case .storage:
            GListGroup(label("Хранилище"), footer: "Куски раздач, которые движок держит для быстрого старта и перемотки.") {
                GListRow("Кэш движка", symbol: "internaldrive") {
                    HStack(spacing: GSpace.m) {
                        if let cacheBytes {
                            Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                                .font(.gCallout.monospacedDigit())
                                .foregroundStyle(GColor.textSecondary)
                        } else {
                            GSpinner(size: 14).foregroundStyle(GColor.textTertiary)
                        }
                        GButton("Очистить", variant: .destructive, size: .small) { confirmClear = true }
                            .disabled(cacheBytes == 0)
                    }
                }
            }
        case .updates:
            #if os(macOS)
            MacUpdateSettings()
            #else
            EmptyView()
            #endif
        case .about:
            GListGroup(label("О приложении"), footer: "Отчёт — один текстовый файл: устройство, настройки (без ключей), журнал за последний час и отчёты о падениях. Его можно отправить в Telegram, почтой или AirDrop.") {
                GListRow("Версия", symbol: "info.circle") { value(Bundle.main.shortVersion) }
                GListRow("Движок", symbol: "gearshape.2") { value("TorrServer MatriX.145") }
                BugReportRow()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: GSpace.xs) {
            Text("Настройки")
                .font(.gTitle)
                .tracking(-0.6)
                .foregroundStyle(GColor.textPrimary)
            Text(GPlatform.isMac ? "Задаётся один раз" : "То, что задаётся один раз, а не на каждый фильм")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
        }
        .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.s)
        .padding(.leading, GPlatform.isMac ? GSpace.s : 0)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.gCallout)
            .foregroundStyle(GColor.textSecondary)
    }

    // MARK: - Группы

    private var releases: some View {
        @Bindable var model = model
        return GListGroup(GPlatform.isMac ? nil : "Раздачи", footer: "Раздачи крупнее потолка уходят вниз списка: на телефоне сорокагигабайтный ремукс не прокачается. Экранки сняты камерой в кинотеатре.") {
            GListRow("Потолок размера", symbol: "externaldrive") {
                Menu {
                    Picker("Потолок размера", selection: $model.preferences.maxSizeBytes) {
                        ForEach(SizeBudget.allCases) { budget in
                            Text(budget.label).tag(budget.bytes)
                        }
                    }
                } label: {
                    GChevron(SizeBudget.label(for: model.preferences.maxSizeBytes))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
            }
            GListRow("Показывать экранки", symbol: "video") {
                Toggle("", isOn: $model.preferences.allowScreeners).toggleStyle(.grain).labelsHidden()
            }
        }
    }

    private var indexer: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: GSpace.s) {
            if !GPlatform.isMac {
                Text("Индексатор").gEyebrowStyle().padding(.horizontal, GSpace.xs)
            }
            VStack(alignment: .leading, spacing: GSpace.m) {
                GTextField("Адрес", text: $model.indexerAddress, symbol: "link")
                    .urlEntry()
                SecureField("Ключ доступа, если нужен", text: $model.indexerKey)
                    .textFieldStyle(.plain)
                    .font(.gBody)
                    .padding(.horizontal, GSpace.m)
                    .frame(height: GPlatform.isMac ? 38 : 44)
                    .background(GColor.raised, in: .rect(cornerRadius: GRadius.m, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: GRadius.m, style: .continuous).strokeBorder(GColor.hairline)
                    }
                HStack(spacing: GSpace.m) {
                    GButton("Проверить соединение", symbol: "antenna.radiowaves.left.and.right", variant: .secondary,
                            size: .small, isLoading: health == .checking) {
                        Task { await check() }
                    }
                    healthLabel
                    Spacer(minLength: 0)
                }
            }
            .gCard(padding: GSpace.m)
            Text("JacRed-совместимый сервер. Адрес хранится в настройках, чтобы при переезде сервиса не пришлось обновлять приложение. Ключ хранится в связке ключей.")
                .font(.gCaption)
                .foregroundStyle(GColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, GSpace.xs)
        }
    }

    private var appearanceGroup: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: GSpace.s) {
            if !GPlatform.isMac {
                Text("Оформление").gEyebrowStyle().padding(.horizontal, GSpace.xs)
            }
            VStack(alignment: .leading, spacing: GSpace.l) {
                HStack {
                    Text("Тема").font(.gBody).foregroundStyle(GColor.textPrimary)
                    Spacer()
                    GSegmented([Appearance.dark, .light, .system], selection: $appearance) { option in
                        switch option {
                        case .dark: "Тёмная"
                        case .light: "Светлая"
                        case .system: "Как в системе"
                        }
                    }
                }
                if GPlatform.isMac {
                    GDivider()
                    HStack {
                        Text("Навигация").font(.gBody).foregroundStyle(GColor.textPrimary)
                        Spacer()
                        GSegmented(["dock", "sidebar"], selection: $macNavigation) {
                            $0 == "dock" ? "Панель снизу" : "Боковая панель"
                        } symbol: {
                            $0 == "dock" ? "dock.rectangle" : "sidebar.left"
                        }
                    }
                }
                GDivider()
                VStack(alignment: .leading, spacing: GSpace.m) {
                    HStack {
                        Text("Акцент").font(.gBody).foregroundStyle(GColor.textPrimary)
                        Spacer()
                        Text(AccentTheme.current.name)
                            .font(.gCallout)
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
                    Text("Акцент — только прогресс и выбранное. Графит оставляет цвет кадрам.")
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                }
            }
            .gCard()
        }
    }

    @ViewBuilder
    private var healthLabel: some View {
        switch health {
        case .unknown:
            EmptyView()
        case .checking:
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

    static func label(for bytes: Int64?) -> String {
        allCases.first { $0.bytes == bytes }?.label ?? bytes.map { "\($0 / 1_000_000_000) ГБ" } ?? "Без ограничения"
    }
}

private extension Bundle {
    var shortVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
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
                .frame(width: 34, height: 34)
            if selected {
                Circle()
                    .strokeBorder(Color(light: hex.light, dark: hex.dark), lineWidth: 2)
                    .frame(width: 44, height: 44)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(theme.darkTextOnDark ? Color(light: 0xFFFFFF, dark: 0x0B0A0F) : .white)
            }
        }
        .frame(width: 44, height: 44)
    }
}
