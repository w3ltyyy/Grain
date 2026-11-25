import Foundation
import AppKit
import SwiftUI

/// Обновления Mac-версии из релизов GitHub.
///
/// Раз в несколько часов приложение спрашивает у GitHub последний релиз.
/// Если его версия новее, внизу окна появляется «Доступна 0.3 ·
/// Обновить»: по нажатию архив скачивается, распаковывается, и
/// небольшой сценарий оболочки после выхода из Grain подменяет приложение
/// новым и запускает его. Пока репозиторий приватный, нужен токен GitHub
/// с правом чтения — он вводится в настройках и хранится в связке ключей.
/// Когда репозиторий станет публичным, токен не понадобится.
@MainActor
@Observable
final class MacUpdater {
    static let shared = MacUpdater()

    /// Откуда брать обновления — задаётся при сборке.
    static let repository = Bundle.main.object(forInfoDictionaryKey: "GrainUpdateRepository") as? String ?? ""
    static let tokenKey = "githubToken"
    private static let assetName = "Grain-mac.zip"

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, notes: String)
        case downloading(Double)
        case installing
        case failed(String)
    }

    private(set) var state = State.idle
    private(set) var lastCheck: Date?
    /// Зритель закрыл подсказку этой версии — до следующей не показываем.
    var dismissedVersion: String? {
        get { UserDefaults.standard.string(forKey: "dismissedUpdate") }
        set { UserDefaults.standard.set(newValue, forKey: "dismissedUpdate") }
    }

    @ObservationIgnored private var release: Release?
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// GitHub ответил так, будто репозитория нет: он закрыт.
    private(set) var needsToken = false

    var hasToken: Bool { !(Keychain.string(for: Self.tokenKey) ?? "").isEmpty }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Проверка при запуске и раз в шесть часов.
    func start() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func setToken(_ token: String) {
        Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: Self.tokenKey)
        Task { await check() }
    }

    // MARK: - Проверка

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let url: URL
            let size: Int
        }
        let tagName: String
        let body: String?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name", body, assets
        }

        var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
    }

    func check() async {
        guard !Self.repository.isEmpty else { return }
        if case .downloading = state { return }
        if state == .installing { return }
        state = .checking
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        authorize(&request)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            lastCheck = Date()
            guard code == 200 else {
                // Приватный репозиторий без токена отвечает 404.
                needsToken = code == 404 || code == 401
                state = code == 404 || code == 401
                    ? .failed(hasToken ? String(localized: "Неверный токен") : String(localized: "Требуется токен"))
                    : .failed(String(localized: "Ошибка сервера \(code)"))
                return
            }
            let latest = try JSONDecoder().decode(Release.self, from: data)
            release = latest
            if Self.isNewer(latest.version, than: Self.currentVersion),
               latest.assets.contains(where: { $0.name == Self.assetName }) {
                state = .available(version: latest.version, notes: latest.body ?? "")
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// «0.10» новее «0.9»: сравнение по числам, а не по строке.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    private func authorize(_ request: inout URLRequest) {
        if let token = Keychain.string(for: Self.tokenKey), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    // MARK: - Установка

    /// macOS запускает приложение из «Загрузок» во временной копии только
    /// для чтения — подменить его там нельзя.
    static var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    func install() async {
        guard let release, let asset = release.assets.first(where: { $0.name == Self.assetName }) else { return }
        guard !Self.isTranslocated else {
            state = .failed(String(localized: "Переместите Grain в папку «Программы»"))
            return
        }
        state = .downloading(0)
        var request = URLRequest(url: asset.url)
        // Через API файл релиза отдаётся только с этим заголовком — так он
        // скачивается и из приватного репозитория.
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        authorize(&request)
        do {
            let (download, response) = try await URLSession.shared.download(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed(String(localized: "Не удалось скачать обновление"))
                return
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grain-update-\(release.version)")
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let zip = folder.appendingPathComponent(Self.assetName)
            try FileManager.default.moveItem(at: download, to: zip)

            state = .installing
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", zip.path, folder.path]
            try unzip.run()
            unzip.waitUntilExit()
            let fresh = folder.appendingPathComponent("Grain.app")
            guard unzip.terminationStatus == 0, FileManager.default.fileExists(atPath: fresh.path) else {
                state = .failed(String(localized: "Архив обновления повреждён"))
                return
            }
            try relaunch(replacingWith: fresh)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Закрыть и открыть заново — после смены языка.
    static func restart() {
        openAfterExit()
        NSApp.terminate(nil)
    }

    /// То же, пока приложение ещё не создано.
    nonisolated static func relaunchNow() {
        openAfterExit()
        exit(0)
    }

    nonisolated private static func openAfterExit() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done; open \"\(Bundle.main.bundlePath)\""]
        try? shell.run()
    }

    /// Сценарий ждёт, пока Grain закроется, кладёт новое приложение на
    /// место старого (старое — в Корзину) и запускает его.
    private func relaunch(replacingWith fresh: URL) throws {
        let current = Bundle.main.bundleURL
        let pid = ProcessInfo.processInfo.processIdentifier
        // Что бы ни пошло не так, Grain в конце открывается — новый или
        // прежний: зритель не должен остаться с закрытым приложением.
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        OLD="$HOME/.Trash/Grain-$(date +%s).app"
        if mv "\(current.path)" "$OLD"; then
          mv "\(fresh.path)" "\(current.path)" || mv "$OLD" "\(current.path)"
          xattr -dr com.apple.quarantine "\(current.path)" 2>/dev/null
        fi
        open "\(current.path)"
        """
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", script]
        try shell.run()
        NSApp.terminate(nil)
    }
}

// MARK: - Подсказка внизу окна

/// «Доступна 0.3 · Обновить» над нижней панелью.
struct MacUpdateBanner: View {
    @State private var updater = MacUpdater.shared

    var body: some View {
        Group {
            switch updater.state {
            case .available(let version, _) where updater.dismissedVersion != version:
                capsule {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("Доступна версия \(version)")
                    Button("Обновить") { Task { await updater.install() } }
                        .buttonStyle(.plain)
                        .fontWeight(.semibold)
                        .foregroundStyle(GColor.textPrimary)
                    Button {
                        updater.dismissedVersion = version
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .help("Не сейчас")
                }
            case .downloading(let fraction):
                capsule {
                    GSpinner(size: 12)
                    Text(fraction > 0 ? "Загрузка обновления \(Int(fraction * 100)) %" : "Загрузка обновления")
                }
            case .installing:
                capsule {
                    GSpinner(size: 12)
                    Text("Установка. Grain перезапустится")
                }
            default:
                EmptyView()
            }
        }
        .animation(GMotion.spring, value: updater.state)
    }

    private func capsule<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: GSpace.s) { content() }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(GColor.textSecondary)
            .padding(.horizontal, GSpace.m)
            .frame(height: 30)
            .background {
                Capsule().fill(.ultraThinMaterial).overlay { Capsule().fill(Color.black.opacity(0.62)) }
            }
            .environment(\.colorScheme, .dark)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Настройки

/// Раздел «Обновления»: версия, проверка и токен GitHub.
struct MacUpdateSettings: View {
    @State private var updater = MacUpdater.shared
    @State private var token = ""
    @State private var editingToken = false

    /// Версия крупно, под ней — что с обновлениями; новая версия — плашкой
    /// с тем, что в ней, и одной большой кнопкой. Токен спрятан: он нужен
    /// раз, пока репозиторий закрыт.
    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    Text("Grain")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .tracking(-1)
                    Text(MacUpdater.currentVersion)
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                }
                .foregroundStyle(GColor.textPrimary)
                HStack(spacing: 8) {
                    Circle().fill(statusTint).frame(width: 8, height: 8)
                    Text(status)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(GColor.textSecondary)
                        .contentTransition(.opacity)
                }
            }

            switch updater.state {
            case .available(let version, let notes):
                releasePlate(version: version, notes: notes)
            case .downloading(let fraction):
                progressPlate(title: String(localized: "Загрузка \(Int(fraction * 100)) %"), fraction: fraction)
            case .installing:
                progressPlate(title: String(localized: "Установка. Grain перезапустится"), fraction: nil)
            default:
                GButton(updater.state == .checking ? String(localized: "Проверка") : String(localized: "Проверить обновления"),
                        symbol: "arrow.triangle.2.circlepath", variant: .secondary,
                        isLoading: updater.state == .checking) {
                    Task { await updater.check() }
                }
                .disabled(updater.state == .checking)
            }

            // Токен нужен, только пока репозиторий закрыт.
            if updater.hasToken || updater.needsToken { tokenBlock }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(GMotion.grow, value: updater.state)
        .animation(GMotion.grow, value: editingToken)
    }

    private func releasePlate(version: String, notes: String) -> some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text("Что нового в \(version)")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
            let lines = Self.highlights(notes)
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 14))
                            .foregroundStyle(GColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            GButton(String(localized: "Обновить до \(version)"), symbol: "arrow.down", variant: .primary, size: .large, fullWidth: true) {
                Task { await updater.install() }
            }
            .padding(.top, 4)
        }
        .padding(GSpace.l)
        .background(GColor.raised, in: .rect(cornerRadius: GRadius.l + 2, style: .continuous))
        .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
    }

    private func progressPlate(title: String, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text(title)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(GColor.textPrimary)
                .contentTransition(.numericText())
            StartBar(progress: fraction)
                .frame(height: 8)
        }
        .padding(GSpace.l)
        .background(GColor.raised, in: .rect(cornerRadius: GRadius.l + 2, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    /// Токен — тихой строкой; поле появляется по нажатию.
    @ViewBuilder
    private var tokenBlock: some View {
        if editingToken {
            VStack(alignment: .leading, spacing: GSpace.s) {
                Text("Репозиторий закрыт. Требуется токен GitHub с доступом на чтение.")
                    .font(.system(size: 13))
                    .foregroundStyle(GColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: GSpace.s) {
                    GTextField(updater.hasToken ? String(localized: "Новый токен") : "github_pat_…", text: $token, symbol: "key")
                    GButton(String(localized: "Сохранить"), variant: .primary, size: .small) {
                        updater.setToken(token)
                        token = ""
                        editingToken = false
                    }
                    .disabled(token.isEmpty)
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else {
            Button { editingToken = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: updater.hasToken ? "checkmark.seal.fill" : "key.fill")
                    Text(updater.hasToken ? "Заменить токен" : "Добавить токен")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(GColor.textSecondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var statusTint: Color {
        switch updater.state {
        case .available, .downloading, .installing: GColor.accent
        case .failed: GColor.warning
        case .upToDate: GColor.positive
        default: GColor.textTertiary
        }
    }

    /// Первые пункты заметок к выпуску без разметки Markdown.
    static func highlights(_ notes: String) -> [String] {
        notes.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("**Full Changelog") }
            .map { line in
                var text = line
                for prefix in ["- ", "* ", "• "] where text.hasPrefix(prefix) { text = "· " + text.dropFirst(prefix.count) }
                return text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            }
            .prefix(5)
            .map { String($0) }
    }

    private var status: String {
        switch updater.state {
        case .idle: String(localized: "Обновления не проверялись")
        case .checking: String(localized: "Проверка")
        case .upToDate: String(localized: "Установлена последняя версия")
        case .available(let version, _): String(localized: "Доступна версия \(version)")
        case .downloading(let fraction): String(localized: "Загрузка \(Int(fraction * 100)) %")
        case .installing: String(localized: "Установка")
        case .failed(let message): message
        }
    }
}
