import SwiftUI
import GrainCore
import GrainIndexers
import GrainPlayer

/// Настройки.
///
/// Группы плотными плитками: слева значок и название, справа — значение или
/// переключатель. Сложное (источники, синхронизация, размер, хранилище)
/// вырастает в окно из своей строки; на iPhone — лист.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("heroTrailers") private var heroTrailers = true
    @AppStorage("autoPiP") private var autoPiP = true
    @AppStorage("shareOnWiFi") private var shareOnWiFi = true
    @AppStorage("autoDownloadNext") private var autoDownloadNext = false
    @AppStorage("episodeAlerts") private var episodeAlerts = false
    @AppStorage(DownloadAlerts.key) private var downloadAlerts = true
    @AppStorage(DownloadManager.cellularKey) private var downloadsOnCellular = false

    @State private var cacheBytes: Int64?
    @State private var panel: Panel?
    @State private var panelSourceID = ""

    enum Panel: String, Identifiable, CaseIterable {
        case sources, sync, size, storage, language, updates, about
        var id: String { rawValue }

        var height: CGFloat {
            switch self {
            case .sources: 680
            case .sync: 720
            case .size: 620
            case .storage: 420
            case .language: 400
            case .updates: 340
            case .about: 760
            }
        }
    }

    /// Из детского профиля — только с PIN, и на один раз.
    @State private var unlocked = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if model.isChild, model.guardian.isSet, !unlocked {
            PINGate { withAnimation(GMotion.grow) { unlocked = true } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GColor.ground)
                .navigationTitle("")
                .inlineNavigationTitle()
        } else {
            content
                .onDisappear { unlocked = false }
                // На Mac разделы живут всегда: ушли с настроек — заперто.
                .onChange(of: model.selectedTab) { unlocked = false }
                .onChange(of: model.activeProfile) { unlocked = false }
                .onChange(of: scenePhase) { _, phase in if phase == .background { unlocked = false } }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                Text("Настройки")
                    .font(.system(size: GPlatform.isMac ? 40 : 34, weight: .bold))
                    .tracking(-1)
                    .foregroundStyle(GColor.textPrimary)
                    .padding(.leading, GSpace.xs)
                if GPlatform.isMac {
                    HStack(alignment: .top, spacing: GSpace.l) {
                        VStack(alignment: .leading, spacing: GSpace.xl) { library; watching; downloads }
                            .frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: GSpace.xl) { look; alerts; app }
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    library
                    watching
                    downloads
                    alerts
                    look
                    app
                }
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.s)
            .padding(.bottom, GSpace.xxxl + 40)
            .frame(maxWidth: GPlatform.isMac ? 1040 : 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .debugScrollable()
        .background(GColor.ground)
        .navigationTitle("")
        .inlineNavigationTitle()
        .task { cacheBytes = await model.cacheSize() }
        .sensoryFeedback(.selection, trigger: model.themeRevision)
        .growingPanel(item: $panel, source: "settings-\(panelSourceID)", width: 560, height: 680) { panel in
            SettingsPanel(panel: panel, cacheBytes: $cacheBytes)
        }
        #if DEBUG && os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .debugSettingsTile)) { note in
            (note.object as? String).flatMap(Panel.init(rawValue:)).map(open) ?? { panel = nil }()
        }
        #endif
    }

    private func open(_ next: Panel) {
        panelSourceID = next.rawValue
        panel = next
    }

    // MARK: - Группы

    private var library: some View {
        SettingsGroup("Библиотека") {
            row(.sources, "Источники", "antenna.radiowaves.left.and.right",
                value: model.sources.isEmpty ? String(localized: "Не добавлены") : "\(model.sources.enabled.count)")
            row(.sync, "Синхронизация", "arrow.triangle.2.circlepath", value: syncValue)
        }
    }

    private var syncValue: String {
        guard model.sync.isEnabled else { return String(localized: "Выключена") }
        let count = model.sync.otherDevices.count + 1
        return Plural.devices(count)
    }

    private var watching: some View {
        @Bindable var model = model
        return SettingsGroup("Просмотр") {
            row(.size, "Максимальный размер", "externaldrive.fill", value: SizeBudget.label(for: model.preferences.maxSizeBytes))
            SettingsToggle("Трейлеры на главной", "play.rectangle.fill", $heroTrailers)
            #if os(iOS)
            SettingsToggle("Картинка в картинке", "pip.fill", $autoPiP)
            #endif
            SettingsToggle("Записи с экрана кинотеатра", "video.fill", $model.preferences.allowScreeners)
            SettingsToggle("Раздавать по Wi‑Fi", "arrow.up.arrow.down", $shareOnWiFi) { model.engineSettingsChanged() }
        }
    }

    private var downloads: some View {
        SettingsGroup("Загрузки") {
            SettingsToggle("Следующая серия заранее", "arrow.down.to.line", $autoDownloadNext)
            #if os(iOS)
            SettingsToggle("По сотовой сети", "antenna.radiowaves.left.and.right.circle.fill", $downloadsOnCellular) {
                model.downloads.policyChanged()
            }
            #endif
            row(.storage, "Кэш", "internaldrive.fill",
                value: cacheBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "")
        }
    }

    private var alerts: some View {
        SettingsGroup("Уведомления") {
            SettingsToggle("Новые серии", "bell.fill", $episodeAlerts) {
                if episodeAlerts { Task { await EpisodeAlerts.enable(model: model) } }
            }
            SettingsToggle("Завершённые загрузки", "checkmark.circle.fill", $downloadAlerts) {
                DownloadAlerts.requestPermission()
            }
        }
    }

    private var look: some View {
        SettingsGroup("Оформление") {
            HStack(spacing: GSpace.m) {
                ForEach([Appearance.dark, .light, .system], id: \.self) { option in
                    Button {
                        withAnimation(GMotion.spring) { appearance = option }
                    } label: {
                        ThemePreview(option: option, selected: appearance == option)
                    }
                    .buttonStyle(.pressable(scale: 0.95))
                    .accessibilityAddTraits(appearance == option ? .isSelected : [])
                }
            }
            .padding(GSpace.m)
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
            .padding(.horizontal, GSpace.s)
            .padding(.bottom, GSpace.s)
            row(.language, "Язык", "globe", value: LanguageChoice.current.title)
        }
    }

    private var app: some View {
        SettingsGroup("Приложение") {
            #if os(macOS)
            row(.updates, "Обновления", "arrow.down.circle.fill", value: updateStatus)
            #endif
            row(.about, "О приложении", "info.circle.fill", value: Bundle.main.marketingVersion)
        }
    }

    #if os(macOS)
    private var updateStatus: String {
        switch MacUpdater.shared.state {
        case .available(let version, _): String(localized: "Доступна \(version)")
        case .downloading: String(localized: "Загрузка")
        case .installing: String(localized: "Установка")
        case .checking: String(localized: "Проверка")
        case .failed: String(localized: "Ошибка")
        case .upToDate, .idle: MacUpdater.currentVersion
        }
    }
    #endif

    private func row(_ target: Panel, _ title: LocalizedStringKey, _ symbol: String, value: String) -> some View {
        Button { open(target) } label: {
            SettingsRow(title: title, symbol: symbol) {
                Text(value)
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(GColor.textTertiary)
            }
        }
        .buttonStyle(.pressable(scale: 0.98))
        .panelSource("settings-\(target.rawValue)")
    }
}

#if DEBUG && os(macOS)
extension Notification.Name {
    static let debugSettingsTile = Notification.Name("Grain.debugSettingsTile")
}
#endif

// MARK: - Строки

/// Группа настроек: заголовок и строки на одной плитке.
private struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey?
    @ViewBuilder let content: () -> Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s + 2) {
            if let title {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .padding(.leading, GSpace.xs)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content() }
                .padding(.vertical, 5)
                .background(GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
        }
    }
}

/// Строка: значок в круге, название и то, что справа.
private struct SettingsRow<Trailing: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: GSpace.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
                .frame(width: 38, height: 38)
                .background(GColor.raised, in: .circle)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
            Spacer(minLength: GSpace.s)
            trailing()
        }
        .padding(.horizontal, GSpace.m)
        .frame(minHeight: 56)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(GColor.raised.opacity(hovering ? 0.5 : 0))
                .padding(.horizontal, 5)
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(GMotion.fade, value: hovering)
    }
}

private struct SettingsToggle: View {
    let title: LocalizedStringKey
    let symbol: String
    @Binding var isOn: Bool
    let changed: () -> Void

    init(_ title: LocalizedStringKey, _ symbol: String, _ isOn: Binding<Bool>, changed: @escaping () -> Void = {}) {
        self.title = title
        self.symbol = symbol
        _isOn = isOn
        self.changed = changed
    }

    var body: some View {
        Button {
            withAnimation(GMotion.snappy) { isOn.toggle() }
            changed()
        } label: {
            SettingsRow(title: title, symbol: symbol) {
                Toggle("", isOn: $isOn)
                    .toggleStyle(.grain)
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.pressable(scale: 0.99))
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? Text("Включено") : Text("Выключено"))
    }
}

// MARK: - Окна

/// Окно настройки: крупный заголовок и содержимое.
private struct SettingsPanel: View {
    let panel: SettingsScreen.Panel
    @Binding var cacheBytes: Int64?
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false

    var body: some View {
        if panel == .sources {
            SourcesPanel()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.xl) {
                    Text(title)
                        .font(.system(size: 28, weight: .bold))
                        .tracking(-0.7)
                        .foregroundStyle(GColor.textPrimary)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, GSpace.l + 4)
                .padding(.top, GSpace.xl + 4)
                .padding(.bottom, GSpace.xl)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background(GColor.surface)
            .presentationDetents(panel == .sync || panel == .size || panel == .about ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(GColor.surface)
            .closableSheet(width: 560, height: panel.height)
            .confirmationDialog("Очистить кэш?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) {
                    Task {
                        cacheBytes = nil
                        await model.clearCache()
                        cacheBytes = await model.cacheSize()
                    }
                }
            }
        }
    }

    private var title: LocalizedStringKey {
        switch panel {
        case .sources: "Источники"
        case .sync: "Синхронизация"
        case .size: "Максимальный размер"
        case .storage: "Кэш"
        case .language: "Язык"
        case .updates: "Обновления"
        case .about: "О приложении"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch panel {
        case .sources: EmptyView()
        case .sync: SyncSettings()
        case .size:
            SizePicker(selection: Binding(
                get: { model.preferences.maxSizeBytes },
                set: { model.preferences.maxSizeBytes = $0 }
            ))
        case .storage:
            VStack(alignment: .leading, spacing: GSpace.l) {
                Text(cacheBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? " ")
                    .font(.system(size: 46, weight: .bold).monospacedDigit())
                    .tracking(-1.5)
                    .foregroundStyle(GColor.textPrimary)
                    .contentTransition(.numericText())
                Text("Фрагменты для быстрого запуска и перемотки. Загрузки сюда не входят.")
                    .font(.system(size: 15))
                    .foregroundStyle(GColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                GButton(String(localized: "Очистить кэш"), symbol: "trash.fill", variant: .destructive, size: .large, fullWidth: true) {
                    confirmClear = true
                }
                .disabled(cacheBytes == 0)
            }
        case .language: LanguagePicker()
        case .updates:
            #if os(macOS)
            MacUpdateSettings()
            #else
            EmptyView()
            #endif
        case .about: AboutPanel()
        }
    }
}

/// Версия, отчёт об ошибке и сведения о данных.
/// «О приложении» — как финальные титры: роль слева, конкретика справа.
/// Строки открываются шторкой одна за другой; версии — настоящие, движок
/// отвечает сам.
private struct AboutPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var engine: String?
    @State private var shown = 0

    private struct Credit: Identifiable {
        let role: String
        let value: String
        var link: String? = nil
        var id: String { role }
    }

    private var credits: [Credit] {
        [
            Credit(role: String(localized: "Версия"), value: Bundle.main.marketingVersion),
            Credit(role: String(localized: "Сборка"), value: infoBuild),
            Credit(role: String(localized: "Движок"), value: "TorrServer " + (engine ?? "…"), link: "https://github.com/YouROK/TorrServer"),
            Credit(role: String(localized: "Плеер"), value: "VLCKit " + PlayerInfo.vlcVersion, link: "https://code.videolan.org/videolan/VLCKit"),
            Credit(role: String(localized: "Система"), value: Self.system),
            Credit(role: String(localized: "Каталог"), value: "TMDB", link: "https://www.themoviedb.org"),
            Credit(role: String(localized: "Где посмотреть"), value: "JustWatch", link: "https://www.justwatch.com"),
            Credit(role: String(localized: "Лицензия"), value: "GPL‑3.0", link: "https://www.gnu.org/licenses/gpl-3.0.html"),
            Credit(role: String(localized: "Исходный код"), value: "GitHub", link: "https://github.com/w3ltyyy/Grain"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            header
            VStack(spacing: 0) {
                ForEach(Array(credits.enumerated()), id: \.element.id) { index, credit in
                    row(credit)
                        // Шторка слева направо, по очереди — как титры.
                        .mask(alignment: .leading) {
                            Rectangle().scaleEffect(x: shown > index ? 1 : 0, anchor: .leading)
                        }
                }
            }
            .padding(.vertical, 6)
            .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
            BugReportRow()
            TelegramRow()
            Text("Сведения о фильмах предоставлены TMDB. Продукт использует TMDB API, но не одобрен и не сертифицирован TMDB. Grain не содержит и не распространяет материалы: источники выбирает пользователь.")
                .font(.system(size: 13.5))
                .foregroundStyle(GColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            for index in 1...credits.count {
                try? await Task.sleep(for: .milliseconds(index == 1 ? 120 : 45))
                withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { shown = index }
            }
        }
        .task {
            let version = try? await model.engineClient().echo()
            withAnimation(GMotion.spring) { engine = version ?? String(localized: "не запущен") }
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline, spacing: GSpace.m) {
            Text(verbatim: "Grain.")
                .font(.system(size: 52, weight: .heavy, design: .rounded))
                .tracking(-2)
                .foregroundStyle(GColor.textPrimary)
            Text(verbatim: Bundle.main.marketingVersion)
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(GColor.onPrimary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(GColor.primaryFill, in: .capsule)
                .alignmentGuide(.lastTextBaseline) { $0[.lastTextBaseline] + 6 }
        }
    }

    private func row(_ credit: Credit) -> some View {
        Button {
            if let link = credit.link, let url = URL(string: link) { openURL(url) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: GSpace.m) {
                Text(credit.role)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
                    .frame(width: 150, alignment: .leading)
                Text(credit.value)
                    .font(.system(size: 16, weight: .semibold).monospacedDigit())
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if credit.link != nil {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(GColor.textSecondary)
                }
            }
            .padding(.horizontal, GSpace.l)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.99))
        .disabled(credit.link == nil)
    }

    private var infoBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }

    /// «macOS 26.2», «iOS 26.1».
    private static var system: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let number = v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
        return (GPlatform.isMac ? "macOS " : "iOS ") + number
    }
}

// MARK: - Язык

/// Язык интерфейса: как в системе или заданный для Grain.
enum LanguageChoice: String, CaseIterable, Identifiable {
    case system, ru, en

    var id: String { rawValue }

    /// Названия языков не переводятся.
    var title: String {
        switch self {
        case .system: String(localized: "Как в системе")
        case .ru: String(localized: "Русский")
        case .en: "English"
        }
    }

    private static let key = "AppleLanguages"

    static var current: LanguageChoice {
        // Своё значение домена приложения, а не унаследованное от системы.
        guard let bundle = Bundle.main.bundleIdentifier,
              let list = UserDefaults.standard.persistentDomain(forName: bundle)?[key] as? [String],
              let first = list.first else { return .system }
        return LanguageChoice(rawValue: String(first.prefix(2))) ?? .system
    }

    func apply() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            UserDefaults.standard.set([rawValue], forKey: Self.key)
        }
    }
}

private struct LanguagePicker: View {
    @State private var selection = LanguageChoice.current
    private let initial = LanguageChoice.current

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            VStack(spacing: 4) {
                ForEach(LanguageChoice.allCases) { option in
                    ChoiceRow(title: option.title, detail: nil, selected: option == selection) {
                        withAnimation(GMotion.snappy) { selection = option }
                        option.apply()
                    }
                }
            }
            if selection != initial {
                Text("Язык изменится после перезапуска Grain.")
                    .font(.system(size: 15))
                    .foregroundStyle(GColor.textSecondary)
                #if os(macOS)
                GButton(String(localized: "Перезапустить"), variant: .primary, size: .large, fullWidth: true) { MacUpdater.restart() }
                #endif
            }
        }
        .animation(GMotion.snappy, value: selection)
    }
}

/// Строка выбора: выбранная — на плотной плитке с галочкой.
private struct ChoiceRow: View {
    let title: String
    let detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 18, weight: .semibold).monospacedDigit())
                    .foregroundStyle(GColor.textPrimary)
                Spacer()
                if let detail {
                    Text(detail)
                        .font(.system(size: 14))
                        .foregroundStyle(GColor.textSecondary)
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 24)
            }
            .padding(.horizontal, GSpace.l)
            .frame(height: 56)
            .background(GColor.raised.opacity(selected ? 1 : 0), in: .rect(cornerRadius: GRadius.xl, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Предельный размер раздачи — строками с тем, что в него помещается.
private struct SizePicker: View {
    @Binding var selection: Int64?

    var body: some View {
        VStack(spacing: 4) {
            ForEach(SizeBudget.allCases) { budget in
                ChoiceRow(title: budget.label, detail: budget.fits, selected: budget.bytes == selection) {
                    withAnimation(GMotion.snappy) { selection = budget.bytes }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Варианты предельного размера раздачи.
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
        guard let bytes else { return String(localized: "Без ограничения") }
        return WatchSheet.sizeLabel(bytes)
    }

    /// Что помещается в такой размер — чтобы выбор был понятен.
    var fits: String? {
        switch self {
        case .gb3: "HD"
        case .gb5: String(localized: "Full HD, сериалы")
        case .gb10: String(localized: "Full HD, фильмы")
        case .gb20: "Full HD"
        case .gb40: "4K"
        case .gb80: "4K Remux"
        case .unlimited: nil
        }
    }

    static func label(for bytes: Int64?) -> String {
        allCases.first { $0.bytes == bytes }?.label ?? bytes.map { WatchSheet.sizeLabel($0) } ?? String(localized: "Без ограничения")
    }
}

// MARK: - Оформление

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
            .frame(height: 78)
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .opacity(selected ? 1 : 0.55)
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(GColor.onPrimary)
                        .frame(width: 24, height: 24)
                        .background(GColor.primaryFill, in: .circle)
                        .padding(6)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            Text(name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? GColor.textPrimary : GColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .animation(GMotion.snappy, value: selected)
    }

    private var name: LocalizedStringKey {
        switch option {
        case .dark: "Тёмная"
        case .light: "Светлая"
        case .system: "Системная"
        }
    }

    /// Окошко: кадр сверху, две строки текста, полоска постеров.
    private func window(dark: Bool) -> some View {
        let ground = dark ? Color(white: 0.16) : Color(white: 0.97)
        let ink = dark ? Color.white : Color.black
        return ZStack(alignment: .topLeading) {
            ground
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(white: 0.4))
                    .frame(height: 28)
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

/// Кружок акцентного цвета; выбранный — крупнее и с галочкой.
private struct AccentSwatch: View {
    let theme: AccentTheme
    let selected: Bool

    var body: some View {
        let hex = theme.hex
        ZStack {
            Circle()
                .fill(Color(light: hex.light, dark: hex.dark))
                .frame(width: selected ? 36 : 28, height: selected ? 36 : 28)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(theme.darkTextOnDark ? Color(light: 0xFFFFFF, dark: 0x0B0A0F) : .white)
            }
        }
        .frame(width: 44, height: 44)
        .animation(GMotion.snappy, value: selected)
    }
}

extension Bundle {
    var marketingVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var shortVersion: String {
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(marketingVersion) (\(build))"
    }
}
