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

        // Без своего стека: настройки открываются из профиля.
        Form {
                Section {
                    Picker("Потолок размера", selection: $model.preferences.maxSizeBytes) {
                        ForEach(SizeBudget.allCases) { budget in
                            Text(budget.label).tag(budget.bytes)
                        }
                    }
                    Toggle("Показывать экранки", isOn: $model.preferences.allowScreeners)
                } header: {
                    Text("Раздачи")
                } footer: {
                    Text("Раздачи крупнее потолка уходят вниз списка: на телефоне сорокагигабайтный ремукс не прокачается. Экранки сняты камерой в кинотеатре.")
                }

                Section {
                    TextField("Адрес", text: $model.indexerAddress)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Ключ доступа, если нужен", text: $model.indexerKey)
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Text("Проверить соединение")
                            Spacer()
                            healthLabel
                        }
                    }
                    .disabled(health == .checking)
                } header: {
                    Text("Индексатор")
                } footer: {
                    Text("JacRed-совместимый сервер. Адрес хранится в настройках, чтобы при переезде сервиса не пришлось обновлять приложение. Ключ хранится в связке ключей.")
                }

                Section {
                    Picker("Тема", selection: $appearance) {
                        Text("Тёмная").tag(Appearance.dark)
                        Text("Светлая").tag(Appearance.light)
                        Text("Как в системе").tag(Appearance.system)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Акцентный цвет")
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
                            }
                        }
                        Text(AccentTheme.current.name)
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                    }
                    .padding(.vertical, 4)
                    .sensoryFeedback(.selection, trigger: model.themeRevision)
                } header: {
                    Text("Оформление")
                }

                Section {
                    Toggle("Делиться на Wi‑Fi", isOn: $shareOnWiFi)
                        .onChange(of: shareOnWiFi) { model.engineSettingsChanged() }
                } header: {
                    Text("Загрузка")
                } footer: {
                    Text("На Wi‑Fi приложение немного отдаёт другим (до 384 КБ/с): пиры охотнее делятся в ответ, и слабые раздачи грузятся заметно быстрее. В сотовой сети отдачи нет никогда. Выключение применится, когда ничего не играет.")
                }
                .tint(Palette.accent)

                Section {
                    Toggle("Окошко при выходе из приложения", isOn: $autoPiP)
                } header: {
                    Text("Плеер")
                } footer: {
                    Text("Свернули приложение — видео продолжается в окошке поверх других, и следующая серия включится прямо в нём. Чуть больше расход батареи: каждый кадр проходит через системный слой. Применяется со следующего видео.")
                }
                .tint(Palette.accent)

                Section {
                    Toggle("Трейлеры в афише", isOn: $heroTrailers)
                    Toggle("Уведомлять о новых сериях", isOn: $episodeAlerts)
                        .onChange(of: episodeAlerts) { _, enabled in
                            if enabled { Task { await EpisodeAlerts.enable(model: model) } }
                        }
                } header: {
                    Text("Главная и уведомления")
                } footer: {
                    Text("Трейлеры идут без звука и только если YouTube доступен. О новых сериях — для сериалов из истории и «Буду смотреть».")
                }
                .tint(Palette.accent)

                Section {
                    LabeledContent("Кэш движка") {
                        if let cacheBytes {
                            Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                        } else {
                            ProgressView()
                        }
                    }
                    Button("Очистить кэш", role: .destructive) { confirmClear = true }
                        .disabled(cacheBytes == 0)
                } header: {
                    Text("Хранилище")
                } footer: {
                    Text("Куски раздач, которые движок держит для быстрого старта и перемотки.")
                }

                Section("О приложении") {
                    LabeledContent("Версия", value: Bundle.main.shortVersion)
                    LabeledContent("Движок", value: "TorrServer MatriX.145")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.ground)
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .task { cacheBytes = await model.cacheSize() }
            .onChange(of: model.indexerAddress) { health = .unknown }
            .onChange(of: model.indexerKey) { health = .unknown }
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

    @ViewBuilder
    private var healthLabel: some View {
        switch health {
        case .unknown:
            EmptyView()
        case .checking:
            ProgressView()
        case .reachable(let detail):
            Label(detail, systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.footnote)
                .foregroundStyle(Palette.seed)
        case .unreachable:
            Label("Недоступен", systemImage: "xmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Palette.warn)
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
