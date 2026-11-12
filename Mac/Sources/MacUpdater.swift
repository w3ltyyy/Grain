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

    static let repository = "w3ltyyy/Grain"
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
                state = code == 404 || code == 401
                    ? .failed(hasToken ? "Токен не подходит к репозиторию" : "Нужен токен GitHub")
                    : .failed("GitHub ответил \(code)")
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
            state = .failed("Перенесите Grain в «Программы» — оттуда он сможет обновляться")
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
                state = .failed("Не удалось скачать обновление")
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
                state = .failed("Архив обновления повреждён")
                return
            }
            try relaunch(replacingWith: fresh)
        } catch {
            state = .failed(error.localizedDescription)
        }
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
                    Text(fraction > 0 ? "Скачиваем обновление · \(Int(fraction * 100))%" : "Скачиваем обновление")
                }
            case .installing:
                capsule {
                    GSpinner(size: 12)
                    Text("Устанавливаем — Grain перезапустится")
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
            .overlay { Capsule().strokeBorder(.white.opacity(0.09)) }
            .environment(\.colorScheme, .dark)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Настройки

/// Раздел «Обновления»: версия, проверка и токен GitHub.
struct MacUpdateSettings: View {
    @State private var updater = MacUpdater.shared
    @State private var token = ""

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            GListGroup(nil, footer: "Новые версии Grain выкладываются релизами на GitHub. Пока репозиторий закрыт, нужен токен с правом только на чтение: github.com → Settings → Developer settings → Fine-grained tokens → доступ к w3ltyyy/Grain, Contents: Read-only. Токен хранится в связке ключей.") {
                GListRow("Версия", symbol: "info.circle") {
                    Text(MacUpdater.currentVersion).font(.gCallout).foregroundStyle(GColor.textSecondary)
                }
                GListRow("Обновления", symbol: "arrow.down.circle") {
                    HStack(spacing: GSpace.m) {
                        Text(status).font(.gCallout).foregroundStyle(GColor.textSecondary).lineLimit(1)
                        if case .available = updater.state {
                            GButton("Обновить", variant: .primary, size: .small) { Task { await updater.install() } }
                        } else {
                            GButton("Проверить", variant: .secondary, size: .small) { Task { await updater.check() } }
                                .disabled(updater.state == .checking)
                        }
                    }
                }
                GListRow("Токен GitHub", symbol: "key") {
                    HStack(spacing: GSpace.s) {
                        SecureField(updater.hasToken ? "Сохранён" : "github_pat_…", text: $token)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                        GButton("Сохранить", variant: .secondary, size: .small) {
                            updater.setToken(token)
                            token = ""
                        }
                        .disabled(token.isEmpty)
                    }
                }
            }
        }
    }

    private var status: String {
        switch updater.state {
        case .idle: "Не проверяли"
        case .checking: "Проверяем…"
        case .upToDate: "Последняя версия"
        case .available(let version, _): "Доступна \(version)"
        case .downloading(let fraction): "Скачиваем · \(Int(fraction * 100))%"
        case .installing: "Устанавливаем…"
        case .failed(let message): message
        }
    }
}
