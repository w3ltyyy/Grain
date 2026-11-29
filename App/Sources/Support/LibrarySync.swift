import Foundation
import SwiftUI
import CryptoKit
import GrainLibrary
import GrainMetadata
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
        /// Кто смотрит на этом устройстве — чтобы остальные могли показать
        /// «Мама — на iPad». В файлах первых версий нет.
        var activeProfile: String?
        /// Источники раздач. В файлах первых версий нет.
        var sources: SourceStore.Shared?
        /// PIN взрослых. В файлах прежних версий нет.
        var guardian: ParentalLock.Record?
    }

    /// Библиотека одного зрителя.
    struct Profile: Codable {
        var name: String?
        /// Цвет кружка зрителя. В файлах первых версий его нет.
        var tint: Int?
        /// Когда меняли имя или цвет — новее побеждает.
        var renamedAt: Date?
        /// Внешность зрителя. В файлах первых версий её нет.
        var look: ProfileLook?
        /// Возрастной порог: −1 — взрослый. В файлах прежних версий нет, и
        /// их молчание порог не снимает.
        var ageLimit: Int?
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
    /// Кто смотрит на других устройствах: имя устройства → зритель.
    private(set) var watchingElsewhere: [String: String] = [:]
    /// Только что связались, а зрителей несколько — спросить, кто смотрит
    /// на этом устройстве.
    var asksWhoIsWatching = false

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
        let names = knownDevices
        watchingElsewhere = Dictionary(uniqueKeysWithValues: knownWatching.compactMap { id, profile in
            names[id].map { ($0, profile) }
        })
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

    /// Кто смотрит на других устройствах: идентификатор устройства → зритель.
    private var knownWatching: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "syncWatching") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "syncWatching") }
    }

    private static func askedWhoIsWatching(_ space: SyncSpace) -> Bool {
        UserDefaults.standard.string(forKey: "syncAskedWho") == space.id
    }

    private static func markAskedWhoIsWatching(_ space: SyncSpace) {
        UserDefaults.standard.set(space.id, forKey: "syncAskedWho")
    }

    /// На каких других устройствах смотрит этот зритель.
    func devices(watching profile: String) -> [String] {
        watchingElsewhere.filter { $0.value == profile }.map(\.key).sorted()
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
        knownWatching = [:]
        watchingElsewhere = [:]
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
        // Снимок удаляется с сервера с повторами: если запрос потеряется,
        // остальные устройства продолжат видеть это как связанное.
        Task {
            for attempt in 0..<4 {
                if (try? await server.remove(space: space.id, device: device)) != nil { return }
                try? await Task.sleep(for: .seconds(2 << attempt))
            }
        }
        SyncSpace.forget()
        self.space = nil
        cursor = 0
        knownDevices = [:]
        knownWatching = [:]
        watchingElsewhere = [:]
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
            lastError = String(localized: "Не удалось сохранить доступ к папке: \(error.localizedDescription)")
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
            if isEnabled { lastError = String(localized: "Нет доступа к папке — выберите её заново.") }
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
                if let guardian = snapshot.guardian { model.guardian.absorb(guardian) }
                model.absorb(snapshot.profiles)
            }
            otherDevices = others.map(\.deviceName)
        }

        let snapshot = Snapshot(
            device: Self.deviceID, deviceName: Self.deviceName, savedAt: Date(),
            profiles: model.syncProfiles,
            deletedProfiles: ProfileStorage.deleted,
            activeProfile: model.activeProfile,
            guardian: model.guardian.record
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
            var watching = since == 0 ? [:] : knownWatching
            for remote in reply.snapshots where remote.device != own {
                guard let plain = try? space.open(remote.blob),
                      let snapshot = try? JSONDecoder().decode(Snapshot.self, from: plain)
                else { continue }
                if let deleted = snapshot.deletedProfiles { model.absorbDeletedProfiles(deleted) }
                if let guardian = snapshot.guardian { model.guardian.absorb(guardian) }
                model.absorb(snapshot.profiles)
                if let sources = snapshot.sources { model.sources.absorb(sources) }
                devices[remote.device] = snapshot.deviceName
                watching[remote.device] = snapshot.activeProfile
            }
            // Отвязанное устройство в «новых снимках» не появится никогда —
            // его убирает только список устройств, который сервер отдаёт
            // целиком. Без него Mac, отвязанный час назад, висел бы на
            // iPhone «связанным» навсегда.
            if let present = reply.devices.map(Set.init) {
                devices = devices.filter { present.contains($0.key) }
                watching = watching.filter { present.contains($0.key) }
            }
            // Первая синхронизация после привязки принесла чужих зрителей —
            // пусть человек выберет, кто смотрит здесь.
            if since == 0, !devices.isEmpty, model.visibleProfiles.count > 1, !Self.askedWhoIsWatching(space) {
                Self.markAskedWhoIsWatching(space)
                asksWhoIsWatching = true
            }
            knownWatching = watching
            watchingElsewhere = Dictionary(uniqueKeysWithValues: watching.compactMap { id, profile in
                devices[id].map { ($0, profile) }
            })
            knownDevices = devices
            otherDevices = devices.values.sorted()
            cursor = reply.version

            let profiles = model.syncProfiles
            let deleted = ProfileStorage.deleted
            let hash = Self.fingerprint(profiles: profiles, deleted: deleted) + model.activeProfile
                + String(model.sources.changedAt?.timeIntervalSince1970 ?? 0)
                + String(model.guardian.record?.changedAt.timeIntervalSince1970 ?? 0)
            if hash != uploadedHash {
                let snapshot = Snapshot(device: own, deviceName: Self.deviceName, savedAt: Date(),
                                        profiles: profiles, deletedProfiles: deleted,
                                        activeProfile: model.activeProfile, sources: model.sources.shared,
                                        guardian: model.guardian.record)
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
    @State private var fallbackFrames: [MediaSummary] = []
    @State private var showsFolder = false

    private var sync: LibrarySync { model.sync }

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            if SyncServer.isConfigured { linked }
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

    /// Сверху — сцена: Mac и второе устройство с кадрами из библиотеки.
    /// Не связано — одна мысль и две кнопки. Связано — устройства списком
    /// титров, состояние одной строкой, без сетки одинаковых плиток.
    @ViewBuilder
    private var linked: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            SyncStage(frames: stageFrames, linked: sync.isLinked, syncing: sync.isSyncing, other: otherKind)
                .frame(maxWidth: .infinity)
                .padding(.vertical, GSpace.s)
                .task { await loadFallbackFrames() }
            // Смена состояния без наложения: старое уходит быстро, новое
            // вырастает следом.
            Group {
                if sync.isLinked { linkedBody } else { unlinkedBody }
            }
            .transition(.asymmetric(
                insertion: .scale(scale: 0.97, anchor: .top).combined(with: .opacity).animation(GMotion.spring.delay(0.12)),
                removal: .opacity.animation(.easeOut(duration: 0.1))
            ))
        }
        .animation(GMotion.spring, value: sync.isLinked)
    }

    private var unlinkedBody: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Одна библиотека на Mac и iPhone")
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(GColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("История, списки и источники — общие. Данные шифруются на устройстве.")
                    .font(.system(size: 15))
                    .foregroundStyle(GColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: GSpace.s) { pairButtons }
                VStack(spacing: GSpace.s) { pairButtons }
            }
        }
    }

    private var linkedBody: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            HStack(alignment: .center, spacing: GSpace.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusTitle)
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.6)
                        .foregroundStyle(sync.lastError == nil ? GColor.textPrimary : GColor.warning)
                        .contentTransition(.opacity)
                    if !status.isEmpty {
                        Text(status)
                            .font(.system(size: 14, weight: .medium).monospacedDigit())
                            .foregroundStyle(GColor.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.numericText())
                    }
                }
                Spacer(minLength: 0)
                SyncNowButton(syncing: sync.isSyncing) { Task { await sync.syncNow() } }
            }
            // Устройства — как титры: имя слева, кто на нём смотрит справа.
            VStack(spacing: 0) {
                deviceLine(LibrarySync.deviceName, note: String(localized: "Это устройство"), isSelf: true)
                ForEach(sync.otherDevices, id: \.self) { name in
                    deviceLine(name, note: watcher(on: name), isSelf: false)
                }
                Button { pairing = .show } label: {
                    HStack(spacing: GSpace.m) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 26)
                        Text("Добавить устройство")
                            .font(.system(size: 16, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(GColor.textPrimary)
                    .padding(.horizontal, GSpace.l)
                    .frame(minHeight: 54)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable(scale: 0.98))
            }
            .padding(.vertical, 4)
            .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
            if model.profiles.count > 1 { viewers }
            HStack(spacing: 8) {
                Image(systemName: "lock.fill").font(.system(size: 13, weight: .semibold))
                Text("Данные шифруются на устройстве.")
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(GColor.textSecondary)
            GButton(String(localized: "Отвязать это устройство"), variant: .destructive, size: .large, fullWidth: true) { confirmUnlink = true }
        }
    }

    private func deviceLine(_ name: String, note: String?, isSelf: Bool) -> some View {
        HStack(spacing: GSpace.m) {
            Image(systemName: Self.symbol(for: name))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isSelf ? GColor.textPrimary : GColor.textSecondary)
                .frame(width: 26)
            Text(name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
                .lineLimit(1)
            Spacer(minLength: GSpace.s)
            if let note {
                Text(note)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, GSpace.l)
        .frame(minHeight: 54)
    }

    /// «смотрит Маша» — кто сейчас на том устройстве.
    private func watcher(on device: String) -> String? {
        guard let id = sync.watchingElsewhere[device],
              let profile = model.profiles.first(where: { $0.id == id }), !profile.hasDefaultName else { return nil }
        return String(localized: "смотрит \(profile.displayName)")
    }

    /// Какой второй предмет рисовать в сцене.
    private var otherKind: SyncStage.Other {
        guard let first = sync.otherDevices.first?.lowercased() else { return .phone }
        if first.contains("ipad") { return .tablet }
        if first.contains("iphone") { return .phone }
        return GPlatform.isMac ? .computer : .phone
    }

    /// Кадры из своей библиотеки: что смотрели и что отложили. Пусто —
    /// тренды недели.
    private var stageFrames: [(backdrop: URL?, poster: URL?)] {
        var seen = Set<Int>()
        let watched: [MediaSummary] = model.history.recentTitles.compactMap(\.item)
        let pool: [MediaSummary] = watched + model.watchlist.items + fallbackFrames
        let items = pool.filter { $0.backdropPath != nil && $0.posterPath != nil && seen.insert($0.id).inserted }.prefix(12)
        let images = model.images
        return items.map { item -> (backdrop: URL?, poster: URL?) in
            (images.url(item.backdropPath, .backdrop), images.url(item.posterPath, .poster))
        }
    }

    private func loadFallbackFrames() async {
        // Своих кадров мало — добавляем тренды недели, чтобы сцене было что
        // передавать.
        guard stageFrames.count < 6, fallbackFrames.isEmpty else { return }
        fallbackFrames = (try? await model.catalog.trending()) ?? []
    }

    /// Какие зрители видны на этом устройстве: на общем телевизоре не всем
    /// нужны все.
    private var viewers: some View {
        VStack(alignment: .leading, spacing: GSpace.s + 2) {
            Text("Зрители на этом устройстве")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
            VStack(spacing: 0) {
                ForEach(model.profiles) { profile in
                    let active = profile.id == model.activeProfile
                    let shown = active || !model.hiddenProfiles.contains(profile.id)
                    HStack(spacing: GSpace.m) {
                        ProfileAvatar(profile: profile, size: 40)
                            .opacity(shown ? 1 : 0.4)
                        Text(profile.displayName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(shown ? GColor.textPrimary : GColor.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: GSpace.s)
                        Toggle("", isOn: Binding(get: { shown }, set: { model.setProfile(profile.id, visible: $0) }))
                            .toggleStyle(.grain)
                            .fixedSize()
                            .disabled(active)
                            .accessibilityLabel(profile.displayName)
                    }
                    .padding(.horizontal, GSpace.m)
                    .frame(minHeight: 56)
                }
            }
            .padding(.vertical, 5)
            .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
            .animation(GMotion.snappy, value: model.hiddenProfiles)
        }
    }

    @ViewBuilder
    private var pairButtons: some View {
        GButton(String(localized: "Показать код"), symbol: "qrcode", variant: .primary, fullWidth: true) { pairing = .show }
        GButton(String(localized: "У меня есть код"), variant: .secondary, fullWidth: true) {
            #if os(iOS)
            pairing = .scan
            #else
            pairing = .enter
            #endif
        }
    }

    private var statusTitle: String {
        if sync.isSyncing { return String(localized: "Синхронизация") }
        if sync.lastError != nil { return String(localized: "Ошибка синхронизации") }
        return sync.lastSync == nil ? String(localized: "Ещё не синхронизировано") : String(localized: "Синхронизировано")
    }

    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("iphone") { return "iphone.gen3" }
        if lower.contains("ipad") { return "ipad" }
        if lower.contains("imac") || lower.contains("studio") || lower.contains("mac mini") { return "desktopcomputer" }
        return "laptopcomputer"
    }

    // MARK: Папка iCloud — запасной способ

    /// Запасной способ свёрнут в одну строку: раскрывается из неё же.
    private var folderGroup: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Button {
                withAnimation(GMotion.grow) { showsFolder.toggle() }
            } label: {
                HStack(spacing: GSpace.s) {
                    Text("Или через папку iCloud")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(GColor.textSecondary)
                        .rotationEffect(.degrees(showsFolder || sync.folderName != nil ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressable(scale: 0.98))
            if showsFolder || sync.folderName != nil { folderContent }
        }
        .padding(GSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        #if os(iOS)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { sync.connect(url) }
        }
        #endif
    }

    @ViewBuilder
    private var folderContent: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            if let folder = sync.folderName {
                VStack(alignment: .leading, spacing: 3) {
                    Label(folder, systemImage: "folder.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Text(status)
                        .font(.system(size: 14))
                        .foregroundStyle(sync.lastError == nil ? GColor.textSecondary : GColor.warning)
                        .lineLimit(2)
                }
                HStack(spacing: GSpace.s) {
                    GButton(String(localized: "Сейчас"), symbol: "arrow.triangle.2.circlepath", variant: .secondary, size: .small,
                            isLoading: sync.isSyncing) { Task { await sync.syncNow() } }
                    GButton(String(localized: "Другая"), variant: .secondary, size: .small) { choose() }
                    GButton(String(localized: "Отключить"), variant: .destructive, size: .small) { sync.disconnect() }
                }
            } else {
                Text(footer)
                    .font(.system(size: 14))
                    .foregroundStyle(GColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: GSpace.s) {
                    #if os(macOS)
                    // Одним нажатием: папка «Grain» в iCloud Drive создаётся
                    // сама — на iPhone выберите её же.
                    if let drive = Self.iCloudDrive {
                        GButton(String(localized: "Подключить"), variant: .secondary, size: .small) { connectDefault(drive) }
                        GButton(String(localized: "Другая…"), variant: .ghost, size: .small) { choose() }
                    } else {
                        GButton(String(localized: "Выбрать папку"), variant: .secondary, size: .small) { choose() }
                    }
                    #else
                    GButton(String(localized: "Выбрать папку"), variant: .secondary, size: .small) { choose() }
                    #endif
                }
            }
        }
        .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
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
        panel.prompt = String(localized: "Выбрать")
        panel.message = String(localized: "Папка для синхронизации — одна и та же на Mac и iPhone")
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
        guard let last = sync.lastSync else { return "" }
        let time = last.formatted(date: .omitted, time: .shortened)
        if sync.otherDevices.isEmpty { return String(localized: "В \(time)") }
        return String(localized: "В \(time)")
    }

    private var footer: String {
        #if os(macOS)
        String(localized: "Выберите одну и ту же папку iCloud Drive на всех устройствах.")
        #else
        String(localized: "Выберите одну и ту же папку iCloud Drive на всех устройствах.")
        #endif
    }
}

/// «Синхронизировать сейчас»: стрелки крутятся, пока идёт обмен, и
/// докручиваются до места пружиной, а не обрываются.
private struct SyncNowButton: View {
    let syncing: Bool
    let action: () -> Void
    @State private var turns: Double = 0

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(GColor.onPrimary)
                .rotationEffect(.degrees(turns * 360))
                .frame(width: 48, height: 48)
                .background(GColor.primaryFill, in: .circle)
        }
        .buttonStyle(.pressable(scale: 0.88))
        .disabled(syncing)
        .help("Синхронизировать сейчас")
        .accessibilityLabel("Синхронизировать сейчас")
        .task(id: syncing) {
            while syncing, !Task.isCancelled {
                withAnimation(.linear(duration: 0.8)) { turns += 1 }
                try? await Task.sleep(for: .milliseconds(800))
            }
            withAnimation(GMotion.pressUp) { turns = turns.rounded(.up) }
        }
    }
}
