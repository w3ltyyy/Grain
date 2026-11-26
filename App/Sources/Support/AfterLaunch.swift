import SwiftUI

// MARK: - Отчёт после падения

/// Следит за отчётами о падениях: появился новый — при запуске Grain
/// предлагает отправить отчёт в Telegram одной кнопкой.
@MainActor @Observable
final class CrashWatch {
    static let shared = CrashWatch()
    var pending = false
    private let key = "seenCrashReports"

    func check() {
        guard TelegramSupport.canSendReports else { return }
        let current = Set(Self.crashFiles())
        guard let seen = UserDefaults.standard.stringArray(forKey: key) else {
            // Первый запуск с этой функцией: прежние падения не в счёт.
            UserDefaults.standard.set(Array(current), forKey: key)
            return
        }
        if !current.subtracting(seen).isEmpty { pending = true }
    }

    func markSeen() {
        UserDefaults.standard.set(Self.crashFiles(), forKey: key)
        pending = false
    }

    /// Только падения: зависания тоже попадают в отчёт, но не повод спрашивать.
    nonisolated static func crashFiles() -> [String] {
        let manager = FileManager.default
        var names = ((try? manager.contentsOfDirectory(atPath: CrashCollector.folder.path)) ?? [])
            .filter { $0.hasPrefix("crash-") }
        #if os(macOS)
        let reports = NSHomeDirectory() + "/Library/Logs/DiagnosticReports"
        names += ((try? manager.contentsOfDirectory(atPath: reports)) ?? [])
            .filter { $0.hasPrefix("Grain") && $0.hasSuffix(".ips") }
        #endif
        return names
    }
}

struct CrashPrompt: ViewModifier {
    let model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var watch = CrashWatch.shared
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .alert("Grain закрылся с ошибкой", isPresented: Binding(
                get: { watch.pending && !model.isChild },
                set: { if !$0 { watch.markSeen() } }
            )) {
                Button("Отправить в Telegram") { send() }
                Button("Не сейчас", role: .cancel) { watch.markSeen() }
            } message: {
                Text("Отчёт поможет найти причину. В нём нет ключей и паролей.")
            }
            .alert("Не удалось отправить", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("Отчёт можно отправить позже: Настройки → О приложении.")
            }
            .task {
                // Не поверх запуска: сначала приложение, потом вопрос.
                try? await Task.sleep(for: .seconds(2))
                watch.check()
            }
    }

    private func send() {
        watch.markSeen()
        Task {
            guard let file = await BugReport.make(model: model) else { return failed = true }
            do {
                openURL(try await TelegramSupport.upload(report: file))
            } catch {
                failed = true
            }
        }
    }
}

// MARK: - Что нового

/// Короткая карточка после обновления: что появилось в этой версии.
enum WhatsNew {
    struct Item: Identifiable {
        let symbol: String
        let title: LocalizedStringKey
        let text: LocalizedStringKey
        var id: String { symbol }
    }

    static var items: [String: [Item]] {
        var notes: [Item] = [
            Item(symbol: "paperplane.fill", title: "Отчёт в Telegram",
                 text: "Отчёт об ошибке уходит в бот одной кнопкой, ответ придёт туда же."),
            Item(symbol: "exclamationmark.bubble.fill", title: "После сбоя",
                 text: "Если Grain закроется с ошибкой, он предложит отправить отчёт."),
            Item(symbol: "person.crop.circle.badge.minus", title: "Удаление зрителя",
                 text: "Удалить можно любого зрителя, кроме основного, — и того, кто смотрит сейчас."),
        ]
        #if os(iOS)
        notes.insert(Item(symbol: "arrow.down.app.fill", title: "Обновления сами",
                          text: "Добавьте Grain в AltStore или SideStore — новые версии будут ставиться без компьютера."),
                     at: 0)
        #endif
        return ["0.22": notes]
    }

    private static let key = "whatsNewSeen"

    /// Показать после обновления, но не при первой установке.
    @MainActor
    static func shouldShow(model: AppModel) -> Bool {
        let version = Bundle.main.marketingVersion
        let seen = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(version, forKey: key) }
        guard items[version] != nil, seen != version else { return false }
        if seen == nil {
            // Ключа нет и у прежних версий: обновился тот, у кого уже есть история или знакомство.
            let used = !model.history.entries.isEmpty
                || UserDefaults.standard.bool(forKey: ProfileStorage.key("onboarded", for: ViewerProfile.main))
            return used
        }
        return true
    }
}

struct WhatsNewSheet: View {
    let items: [WhatsNew.Item]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            Text("Что нового в Grain \(Bundle.main.marketingVersion)")
                .font(.system(size: 28, weight: .bold))
                .tracking(-0.7)
                .foregroundStyle(GColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: GSpace.l) {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: GSpace.m) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(GColor.textPrimary)
                            .frame(width: 44, height: 44)
                            .background(GColor.raised, in: .circle)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(GColor.textPrimary)
                            Text(item.text)
                                .font(.system(size: 14))
                                .foregroundStyle(GColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: GSpace.s) {
                GButton(String(localized: "Продолжить"), variant: .primary, size: .large, fullWidth: true) { dismiss() }
                if let channel = URL(string: "https://t.me/GrainAppHub"), TelegramSupport.isAvailable {
                    GButton(String(localized: "Новости в Telegram"), symbol: "paperplane", variant: .ghost,
                            size: .large, fullWidth: true) { openURL(channel) }
                }
            }
        }
        .padding(GSpace.xl + 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GColor.surface)
        .presentationBackground(GColor.surface)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .closableSheet(width: 520, height: CGFloat(260 + items.count * 86))
    }
}

struct WhatsNewPrompt: ViewModifier {
    let model: AppModel
    @State private var items: [WhatsNew.Item]?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { items != nil }, set: { if !$0 { items = nil } })) {
                if let items { WhatsNewSheet(items: items) }
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                guard !model.isChild, WhatsNew.shouldShow(model: model) else { return }
                items = WhatsNew.items[Bundle.main.marketingVersion]
            }
    }
}
