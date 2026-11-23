import Foundation
import SwiftUI
import CryptoKit
import GrainLibrary
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Синхронизация истории, «Буду смотреть» и выбора озвучек между
/// устройствами.
///
/// Два способа, слияние одно. Основной — связка по QR или коду через
/// свой сервер (`server/sync`): снимки шифруются ключом, который есть только
/// на устройствах. Запасной — папка в iCloud Drive: каждое устройство пишет
/// туда свой файл `Grain-<устройство>.json`. В обоих случаях устройство
/// читает снимки остальных и сливает: по каждой записи побеждает более
/// свежая, удаления переносятся вместе с датой.
@MainActor
@Observable
final class LibrarySync {
    /// Что лежит в файле устройства.
    struct Snapshot: Codable {
        var device: String
        var deviceName: String
        var savedAt: Date
        var profiles: [String: Profile]
        /// Удалённые зрители. В файлах первых версий нет.
        var deletedProfiles: [String: Date]?
    }

    /// Библиотека одного зрителя.
    struct Profile: Codable {
        var name: String?
        /// Цвет кружка зрителя. В файлах первых версий его нет.
        var tint: Int?
        var history: WatchHistory
        var watchlist: Watchlist
        var memory: ChoiceMemory
        var removedHistory: [String: Date]
        var removedWatchlist: [String: Date]
    }

    @ObservationIgnored weak var model: AppModel?

    private(set) var folderName: String?
    /// Пространство связанных устройств (QR или код).
    private(set) var space: SyncSpace?
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    /// Сколько ещё устройств пишет в папку.
    private(set) var otherDevices: [String] = []
    private(set) var isSyncing = false

    var isEnabled: Bool { folderName != nil || space != nil }
    var isLinked: Bool { space != nil }

    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?

    private static let bookmarkKey = "syncFolderBookmark"

    static let deviceID: String = {
        if let id = UserDefaults.standard.string(forKey: "syncDeviceID") { return id }
        let id = UUID().uuidString.prefix(8).lowercased()
        UserDefaults.standard.set(String(id), forKey: "syncDeviceID")
        return String(id)
    }()

    static var deviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }

    init() {
        space = SyncSpace.load()
        if space == nil { folderName = (try? resolveFolder())?.lastPathComponent }
        otherDevices = knownDevices.values.sorted()
    }

    // MARK: - Связанные устройства

    private let server = SyncServer(session: AppNetwork.session)

    /// Последняя версия, которую видели на сервере: дальше забираем только новое.
    private var cursor: Int64 {
        get { Int64(UserDefaults.standard.integer(forKey: "syncCursor")) }
        set { UserDefaults.standard.set(Int(newValue), forKey: "syncCursor") }
    }

    /// Другие устройства пространства: идентификатор → имя.
    private var knownDevices: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "syncDevices") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "syncDevices") }
    }

    /// Отпечаток последнего отправленного снимка: без изменений не отправляем.
    private var uploadedHash: String? {
        get { UserDefaults.standard.string(forKey: "syncUploadedHash") }
        set { UserDefaults.standard.set(newValue, forKey: "syncUploadedHash") }
    }

    /// Устройство вошло в пространство: своё новое или чужое по QR/коду.
    /// Папка iCloud при этом отключается — способ один.
    func link(_ space: SyncSpace) {
        disconnect()
        space.save()
        self.space = space
        cursor = 0
        knownDevices = [:]
        uploadedHash = nil
        otherDevices = []
        lastError = nil
        Task { await syncNow() }
    }

    /// Пространство для показа QR: есть — то же, нет — новое.
    func ensureSpace() -> SyncSpace {
        if let space { return space }
        let fresh = SyncSpace.generate()
        link(fresh)
        return fresh
    }

    /// Отвязать это устройство: его снимок удаляется с сервера, остальные
    /// устройства продолжают синхронизироваться между собой.
    func unlink() {
        guard let space else { return }
        let device = Self.deviceID
        let server = self.server
        Task { try? await server.remove(space: space.id, device: device) }
        SyncSpace.forget()
        self.space = nil
        cursor = 0
        knownDevices = [:]
        uploadedHash = nil
        otherDevices = []
        lastSync = nil
        lastError = nil
    }

    /// Опубликовать пропуск для восьмисимвольного кода.
    func publishCode(_ code: String) async throws {
        let space = ensureSpace()
        try await server.publish(code: code, space: space, deviceName: Self.deviceName)
    }

    /// Войти по коду с другого устройства. Возвращает имя того устройства.
    func redeem(code: String) async throws -> String? {
        let (space, name) = try await server.redeem(code: code)
        link(space)
        return name
    }

    // MARK: - Папка

    /// Зритель выбрал папку. Доступ к ней сохраняется закладкой: после
    /// перезапуска выбирать снова не нужно.
    func connect(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            folderName = url.lastPathComponent
            lastError = nil
            Task { await syncNow() }
        } catch {
            lastError = "Не удалось сохранить доступ к папке: \(error.localizedDescription)"
        }
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        guard folderName != nil else { return }
        folderName = nil
        lastSync = nil
        otherDevices = []
        lastError = nil
    }

    private func resolveFolder() throws -> URL? {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
        }
        return url
    }

    // MARK: - Когда синхронизировать

    /// Что-то поменялось локально — синхронизируем чуть позже, одним
    /// разом: во время просмотра позиция пишется каждые несколько секунд.
    func schedule(after delay: Duration = .seconds(10)) {
        guard isEnabled else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// Приложение на экране: синхронизация сразу и раз в минуту.
    func appBecameActive() {
        guard isEnabled else { return }
        Task { await syncNow() }
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                await self?.syncNow()
            }
        }
    }

    /// Уходим в фон — записываем своё, чтобы другое устройство увидело.
    /// На iPhone просим у системы немного времени: иначе приложение могли
    /// усыпить раньше, чем файл допишется.
    func appWillResignActive() {
        heartbeat?.cancel()
        heartbeat = nil
        guard isEnabled else { return }
        pending?.cancel()
        #if os(iOS)
        backgroundToken = UIApplication.shared.beginBackgroundTask(withName: "grain-sync") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        Task {
            await syncNow()
            endBackgroundTask()
        }
        #else
        Task { await syncNow() }
        #endif
    }

    #if os(iOS)
    @ObservationIgnored private var backgroundToken = UIBackgroundTaskIdentifier.invalid

    private func endBackgroundTask() {
        guard backgroundToken != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundToken)
        backgroundToken = .invalid
    }
    #endif

    // MARK: - Синхронизация

    func syncNow() async {
        guard let model, !isSyncing else { return }
        if let space {
            isSyncing = true
            defer { isSyncing = false }
            await syncWithServer(space, model: model)
            return
        }
        guard let folder = try? resolveFolder() else {
            if isEnabled { lastError = "Нет доступа к папке — выберите её заново." }
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        let own = "Grain-\(Self.deviceID).json"
        let result = await Task.detached { Self.readOthers(in: folder, except: own) }.value
        switch result {
        case .failure(let error):
            lastError = error.localizedDescription
            GrainLog.sync.error("Синхронизация: \(error.localizedDescription, privacy: .public)")
            return
        case .success(let others):
            for snapshot in others {
                if let deleted = snapshot.deletedProfiles { model.absorbDeletedProfiles(deleted) }
                model.absorb(snapshot.profiles)
            }
            otherDevices = others.map(\.deviceName)
        }

        let snapshot = Snapshot(
            device: Self.deviceID, deviceName: Self.deviceName, savedAt: Date(),
            profiles: model.syncProfiles,
            deletedProfiles: ProfileStorage.deleted
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        if let error = await Task.detached(operation: { Self.write(data, to: folder.appendingPathComponent(own), folder: folder) }).value {
            lastError = error.localizedDescription
            return
        }
        lastError = nil
        lastSync = Date()
    }

    /// Обмен с сервером: забрать изменившиеся снимки других устройств,
    /// слить, отправить свой — только если библиотека изменилась.
    private func syncWithServer(_ space: SyncSpace, model: AppModel) async {
        let own = Self.deviceID
        do {
            let since = cursor
            let reply = try await server.snapshots(space: space.id, since: since)
            var devices = since == 0 ? [:] : knownDevices
            for remote in reply.snapshots where remote.device != own {
                guard let plain = try? space.open(remote.blob),
                      let snapshot = try? JSONDecoder().decode(Snapshot.self, from: plain)
                else { continue }
                if let deleted = snapshot.deletedProfiles { model.absorbDeletedProfiles(deleted) }
                model.absorb(snapshot.profiles)
                devices[remote.device] = snapshot.deviceName
            }
            knownDevices = devices
            otherDevices = devices.values.sorted()
            cursor = reply.version

            let profiles = model.syncProfiles
            let deleted = ProfileStorage.deleted
            let hash = Self.fingerprint(profiles: profiles, deleted: deleted)
            if hash != uploadedHash {
                let snapshot = Snapshot(device: own, deviceName: Self.deviceName, savedAt: Date(),
                                        profiles: profiles, deletedProfiles: deleted)
                let sealed = try space.seal(try JSONEncoder().encode(snapshot))
                try await server.upload(space: space.id, device: own, sealed: sealed)
                uploadedHash = hash
            }
            lastError = nil
            lastSync = Date()
        } catch {
            lastError = error.localizedDescription
            GrainLog.sync.error("Синхронизация с сервером: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Отпечаток содержимого без даты снимка: одинаковая библиотека —
    /// одинаковый отпечаток, и лишняя отправка не нужна.
    private static func fingerprint(profiles: [String: Profile], deleted: [String: Date]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        struct Content: Encodable { let profiles: [String: Profile]; let deleted: [String: Date] }
        let data = (try? encoder.encode(Content(profiles: profiles, deleted: deleted))) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Файлы

    private nonisolated static func readOthers(in folder: URL, except own: String) -> Result<[Snapshot], Error> {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let names: [String]
        do {
            names = try manager.contentsOfDirectory(atPath: folder.path)
        } catch {
            return .failure(error)
        }
        var snapshots: [Snapshot] = []
        for name in names {
            // Файл другого устройства ещё в облаке: просим скачать — он
            // будет готов к следующей синхронизации.
            if name.hasPrefix(".Grain-"), name.hasSuffix(".json.icloud") {
                let real = String(name.dropFirst().dropLast(".icloud".count))
                try? manager.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(real))
                continue
            }
            guard name.hasPrefix("Grain-"), name.hasSuffix(".json"), name != own else { continue }
            let url = folder.appendingPathComponent(name)
            var coordinationError: NSError?
            var data: Data?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
                data = try? Data(contentsOf: url)
            }
            if let data, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
                snapshots.append(snapshot)
            }
        }
        return .success(snapshots)
    }

    private nonisolated static func write(_ data: Data, to url: URL, folder: URL) -> Error? {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            do { try data.write(to: url, options: .atomic) } catch { writeError = error }
        }
        return coordinationError ?? writeError
    }
}

// MARK: - Настройки

/// Раздел «Синхронизация»: выбрать папку в iCloud Drive, посмотреть,
/// когда синхронизировались и с какими устройствами.
struct SyncSettings: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var pairing: PairingScreen.Mode?
    @State private var confirmUnlink = false

    private var sync: LibrarySync { model.sync }

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            linked
            if !sync.isLinked { folderGroup }
        }
        .sheet(item: $pairing) { mode in
            PairingScreen(mode: mode)
                .presentationDragIndicator(.visible)
                .closableSheet(width: 520, height: 760)
        }
        .confirmationDialog("Отвязать это устройство?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Отвязать", role: .destructive) { sync.unlink() }
        } message: {
            Text("Библиотека на этом устройстве останется, но перестанет обновляться с других.")
        }
    }

    // MARK: Связанные устройства

    @ViewBuilder
    private var linked: some View {
        if sync.isLinked {
            GListGroup(GPlatform.isMac ? nil : "Синхронизация", footer: "Снимки библиотеки шифруются на устройстве — сервер их прочитать не может.") {
                GListRow("Связано", symbol: "checkmark.circle") {
                    Text(sync.otherDevices.isEmpty ? "Только это устройство" : sync.otherDevices.joined(separator: ", "))
                        .font(.gCallout).foregroundStyle(GColor.textSecondary).lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
                GListRow("Состояние", symbol: sync.lastError == nil ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle") {
                    HStack(spacing: GSpace.m) {
                        if sync.isSyncing {
                            GSpinner(size: 14).foregroundStyle(GColor.textTertiary)
                        } else {
                            Text(status).font(.gCallout)
                                .foregroundStyle(sync.lastError == nil ? GColor.textSecondary : GColor.warning)
                                .lineLimit(2)
                                .multilineTextAlignment(.trailing)
                        }
                        GButton("Сейчас", variant: .secondary, size: .small) { Task { await sync.syncNow() } }
                            .disabled(sync.isSyncing)
                    }
                }
                GListRow("Устройства", symbol: "plus.circle") {
                    HStack(spacing: GSpace.s) {
                        GButton("Отвязать", variant: .destructive, size: .small) { confirmUnlink = true }
                        GButton("Добавить", variant: .primary, size: .small) { pairing = .show }
                    }
                }
            }
        } else {
            GListGroup(GPlatform.isMac ? nil : "Синхронизация") {
                VStack(alignment: .leading, spacing: GSpace.l) {
                    HStack(alignment: .top, spacing: GSpace.m) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(GColor.textSecondary)
                            .frame(width: 36, height: 36)
                            .background(GColor.raised, in: .rect(cornerRadius: GRadius.s, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Связать устройства")
                                .font(.gBody.weight(.semibold))
                                .foregroundStyle(GColor.textPrimary)
                            Text("История, «Буду смотреть» и озвучки станут общими на Mac и iPhone. Шифруется на устройстве.")
                                .font(.gCaption)
                                .foregroundStyle(GColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(spacing: GSpace.s) {
                        GButton("У меня есть код", variant: .secondary, size: .small, fullWidth: true) {
                            #if os(iOS)
                            pairing = .scan
                            #else
                            pairing = .enter
                            #endif
                        }
                        GButton("Показать код", symbol: "qrcode", variant: .primary, size: .small, fullWidth: true) {
                            pairing = .show
                        }
                    }
                }
                .padding(GSpace.l)
            }
        }
    }

    // MARK: Папка iCloud — запасной способ

    private var folderGroup: some View {
        GListGroup(GPlatform.isMac ? "Или через папку" : "Или через папку", footer: footer) {
            if let folder = sync.folderName {
                GListRow("Папка", symbol: "folder") {
                    Text(folder).font(.gCallout).foregroundStyle(GColor.textSecondary).lineLimit(1)
                }
                GListRow("Состояние", symbol: sync.lastError == nil ? "checkmark.icloud" : "exclamationmark.icloud") {
                    HStack(spacing: GSpace.m) {
                        if sync.isSyncing {
                            GSpinner(size: 14).foregroundStyle(GColor.textTertiary)
                        } else {
                            Text(status).font(.gCallout)
                                .foregroundStyle(sync.lastError == nil ? GColor.textSecondary : GColor.warning)
                                .lineLimit(2)
                                .multilineTextAlignment(.trailing)
                        }
                        GButton("Сейчас", variant: .secondary, size: .small) { Task { await sync.syncNow() } }
                            .disabled(sync.isSyncing)
                    }
                }
                GListRow("Другая папка", symbol: "arrow.triangle.2.circlepath") {
                    HStack(spacing: GSpace.s) {
                        GButton("Выбрать", variant: .secondary, size: .small) { choose() }
                        GButton("Отключить", variant: .destructive, size: .small) { sync.disconnect() }
                    }
                }
            } else {
                GListRow("Папка в iCloud Drive", symbol: "icloud") {
                    HStack(spacing: GSpace.s) {
                        #if os(macOS)
                        // Одним нажатием: папка «Grain» в iCloud Drive создаётся
                        // сама — на iPhone выберите её же.
                        if let drive = Self.iCloudDrive {
                            GButton("Другая…", variant: .secondary, size: .small) { choose() }
                            GButton("Подключить", variant: .primary, size: .small) { connectDefault(drive) }
                        } else {
                            GButton("Выбрать", variant: .primary, size: .small) { choose() }
                        }
                        #else
                        GButton("Выбрать", variant: .primary, size: .small) { choose() }
                        #endif
                    }
                }
            }
        }
        #if os(iOS)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { sync.connect(url) }
        }
        #endif
    }

    private func choose() {
        #if os(macOS)
        // Своё окно выбора вместо `fileImporter`: в нём «Открыть» на папке
        // заходило внутрь неё, а не выбирало её.
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Выбрать"
        panel.message = "Папка для синхронизации — одна и та же на Mac и iPhone"
        panel.directoryURL = Self.iCloudDrive
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sync.connect(url)
        #else
        picking = true
        #endif
    }

    #if os(macOS)
    /// iCloud Drive на этом Mac, если вход в iCloud выполнен и Drive включён.
    static var iCloudDrive: URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func connectDefault(_ drive: URL) {
        let folder = drive.appendingPathComponent("Grain", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        sync.connect(folder)
    }
    #endif

    private var status: String {
        if let error = sync.lastError { return error }
        guard let last = sync.lastSync else { return "Ещё не синхронизировались" }
        let time = last.formatted(date: .omitted, time: .shortened)
        if sync.otherDevices.isEmpty { return "В \(time) · других устройств пока нет" }
        return "В \(time) · с \(sync.otherDevices.joined(separator: ", "))"
    }

    private var footer: String {
        #if os(macOS)
        "Папка «Grain» в iCloud Drive — на iPhone выберите её же, и история, список и озвучки станут общими."
        #else
        "Та же папка, что на Mac (обычно iCloud Drive → Grain), — и история, список и озвучки станут общими."
        #endif
    }
}
