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

    var body: some View {
        @Bindable var model = model

        // Без своего стека: на iPhone настройки открываются из профиля.
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                header
                releases
                indexer
                appearanceGroup
                GListGroup("Загрузка", footer: "На Wi‑Fi приложение немного отдаёт другим (до 384 КБ/с): пиры охотнее делятся в ответ, и слабые раздачи грузятся заметно быстрее. В сотовой сети отдачи нет никогда. Выключение применится, когда ничего не играет.") {
                    GListRow("Делиться на Wi‑Fi", symbol: "arrow.up.arrow.down") {
                        Toggle("", isOn: $shareOnWiFi).toggleStyle(.grain).labelsHidden()
                            .onChange(of: shareOnWiFi) { model.engineSettingsChanged() }
                    }
                }
                GListGroup("Плеер", footer: "Свернули приложение — видео продолжается в окошке поверх других, и следующая серия включится прямо в нём. Чуть больше расход батареи. Применяется со следующего видео.") {
                    GListRow("Окошко при выходе из приложения", symbol: "pip") {
                        Toggle("", isOn: $autoPiP).toggleStyle(.grain).labelsHidden()
                    }
                }
                GListGroup("Главная и уведомления", footer: "Трейлеры идут без звука и только если YouTube доступен. О новых сериях — для сериалов из истории и «Буду смотреть».") {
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
                GListGroup("Хранилище", footer: "Куски раздач, которые движок держит для быстрого старта и перемотки.") {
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
                GListGroup("О приложении") {
                    GListRow("Версия", symbol: "info.circle") { value(Bundle.main.shortVersion) }
                    GListRow("Движок", symbol: "gearshape.2") { value("TorrServer MatriX.145") }
                }
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.bottom, GSpace.xxxl)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: GPlatform.isMac ? .leading : .center)
        }
        .scrollIndicators(.hidden)
        .debugScrollable()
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

    private var header: some View {
        VStack(alignment: .leading, spacing: GSpace.xs) {
            Text("Настройки")
                .font(.gTitle)
                .tracking(-0.6)
                .foregroundStyle(GColor.textPrimary)
            Text("То, что задаётся один раз, а не на каждый фильм")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
        }
        .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.s)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.gCallout)
            .foregroundStyle(GColor.textSecondary)
    }

    // MARK: - Группы

    private var releases: some View {
        @Bindable var model = model
        return GListGroup("Раздачи", footer: "Раздачи крупнее потолка уходят вниз списка: на телефоне сорокагигабайтный ремукс не прокачается. Экранки сняты камерой в кинотеатре.") {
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
            Text("Индексатор").gEyebrowStyle().padding(.horizontal, GSpace.xs)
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
            Text("Оформление").gEyebrowStyle().padding(.horizontal, GSpace.xs)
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
