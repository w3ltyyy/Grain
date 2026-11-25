import SwiftUI
import UniformTypeIdentifiers
import GrainCore
import GrainIndexers
import GrainRelease

extension TorrentCandidate {
    /// Раздача из магнит-ссылки, открытой извне — из браузера или
    /// мессенджера. Нужна, когда индексатор раздачу не нашёл, а
    /// пользователь нашёл её сам.
    ///
    /// Размера и сидов в магните нет, поэтому они нулевые; настоящие
    /// цифры появятся на экране подготовки, когда движок подключится.
    static func fromMagnet(_ url: URL) -> TorrentCandidate? {
        guard url.scheme?.lowercased() == "magnet",
              let hash = InfoHash.fromMagnet(url.absoluteString) else { return nil }

        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "dn" }?
            .value ?? hash.value

        return TorrentCandidate(
            infoHash: hash,
            title: name,
            tracker: Tracker("magnet"),
            magnet: url.absoluteString,
            sizeBytes: 0,
            seeders: 0,
            leechers: 0,
            parsed: ReleaseParser().parse(title: name, tracker: "magnet")
        )
    }

    /// Раздача из файла `.torrent`. `nil` — файл не тот или повреждён.
    static func fromTorrent(_ file: TorrentFileInfo) -> TorrentCandidate? {
        guard let hash = InfoHash(file.hash) else { return nil }
        let name = file.name ?? hash.value
        return TorrentCandidate(
            infoHash: hash,
            title: name,
            tracker: Tracker("torrent"),
            magnet: MagnetLink.make(hash: hash, name: name, trackers: file.trackers, webSeeds: file.webSeeds),
            sizeBytes: file.size,
            seeders: 0,
            leechers: 0,
            parsed: ReleaseParser().parse(title: name, tracker: "torrent")
        )
    }
}

extension UTType {
    static let torrent = UTType(importedAs: "org.bittorrent.torrent", conformingTo: .data)
}

extension AppModel {
    /// Всё, что пришло извне: свои ссылки, магниты и файлы `.torrent`.
    func open(external url: URL) {
        if isChild, url.isFileURL || url.scheme?.lowercased() == "magnet" {
            openFailure = String(localized: "Недоступно в детском профиле")
        } else if url.isFileURL {
            openTorrent(file: url)
        } else if !handle(url) {
            openedMagnet = TorrentCandidate.fromMagnet(url)
        }
    }

    nonisolated fileprivate static let dropFolder = "GrainDrop"

    /// Файл больше этого — точно не `.torrent`.
    private static let torrentLimit = 12 << 20

    private func openTorrent(file url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size < Self.torrentLimit, let data = try? Data(contentsOf: url),
              let file = TorrentFileInfo(data), let candidate = TorrentCandidate.fromTorrent(file) else {
            openFailure = String(localized: "Файл повреждён или это не торрент.")
            return
        }
        // Копии — из «Входящих» iOS и из перетаскивания — больше не нужны.
        if url.path.contains("/Documents/Inbox/") || url.path.contains("/\(Self.dropFolder)/") { try? FileManager.default.removeItem(at: url) }
        Task {
            // Движок получает файл целиком — состав раздачи известен сразу.
            // Не вышло — откроется по магниту.
            if let client = try? await engineClient() { try? await client.upload(torrent: data) }
            openedMagnet = candidate
        }
    }
}

/// Перетаскивание `.torrent` и магнит-ссылок в окно и сообщение о
/// негодном файле.
struct TorrentDrop: ViewModifier {
    let model: AppModel
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.torrent, .fileURL, .url, .plainText], isTargeted: $targeted) { providers in
                providers.contains { take($0) }
            }
            .overlay {
                if targeted {
                    ZStack {
                        Color.black.opacity(0.6).ignoresSafeArea()
                        VStack(spacing: GSpace.l) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(GColor.textPrimary)
                                .frame(width: 84, height: 84)
                                .background(GColor.textPrimary.opacity(0.12), in: .circle)
                            Text("Открыть торрент")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(GColor.textPrimary)
                        }
                        .padding(.horizontal, 48)
                        .padding(.vertical, 36)
                        .background(GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .animation(GMotion.fade, value: targeted)
            .alert("Не удалось открыть", isPresented: Binding(
                get: { model.openFailure != nil }, set: { if !$0 { model.openFailure = nil } }
            )) {
                Button("OK") {}
            } message: {
                Text(model.openFailure ?? "")
            }
    }

    private func take(_ provider: NSItemProvider) -> Bool {
        let model = model
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL || url.scheme?.lowercased() == "magnet" else { return }
                Task { @MainActor in model.open(external: url) }
            }
            return true
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.torrent.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.torrent.identifier) { url, _ in
                guard let url else { return }
                // Файл живёт только до конца этого вызова.
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(AppModel.dropFolder, isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let copy = folder.appendingPathComponent(UUID().uuidString + ".torrent")
                guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                Task { @MainActor in model.open(external: copy) }
            }
            return true
        }
        if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      text.lowercased().hasPrefix("magnet:"), let url = URL(string: text) else { return }
                Task { @MainActor in model.open(external: url) }
            }
            return true
        }
        return false
    }
}
