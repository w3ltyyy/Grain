import Foundation
import ImageIO
import UniformTypeIdentifiers
import WidgetKit
import GrainMetadata
import GrainLibrary

/// Кладёт снимок для виджетов: «Продолжить», рекомендации, «Буду смотреть»
/// и зрители.
///
/// Позиция сохраняется раз в десять секунд, а виджет так часто
/// перерисовывать незачем: он обновляется, когда меняется состав, и не чаще
/// раза в десять минут, пока идёт просмотр.
@MainActor
enum WidgetPublisher {
    private static var last = WidgetSnapshot()
    private static var lastReload = Date.distantPast
    private static var pending: Task<Void, Never>?

    /// Вызовы частые — публикация одна, чуть погодя.
    static func publish(model: AppModel) {
        SpotlightIndex.publish(model: model)
        pending?.cancel()
        pending = Task { [weak model] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let model else { return }
            await write(model)
        }
    }

    private static func write(_ model: AppModel) async {
        guard let folder = WidgetSnapshot.folder else { return }
        let items = Array(model.history.continueWatching().filter { model.isVisible($0.progress.item) }.prefix(4))
        let entries = items.map { item -> WidgetSnapshot.Entry in
            let progress = item.progress
            return WidgetSnapshot.Entry(
                key: progress.titleKey,
                title: progress.item?.title ?? progress.title,
                subtitle: subtitle(item),
                fraction: { if case .resume = item { return progress.fraction } else { return 0 } }(),
                imageFile: progress.item.map { "wide-\($0.kind.rawValue)-\($0.id).jpg" }
            )
        }
        let recommended = model.recommendations.forYou.prefix(8).map(\.item)
        let saved = model.watchlist.items.filter { model.isVisible($0) }.prefix(8)
        var snapshot = WidgetSnapshot(
            entries: entries,
            recommended: recommended.map(poster),
            watchlist: saved.map(poster),
            viewers: model.visibleProfiles.prefix(8).map { .init(id: $0.id, name: $0.displayName, look: $0.look) },
            activeViewer: model.activeProfile
        )
        // Лента ещё не загружена — показываем прежние рекомендации, если
        // они этого же зрителя.
        if recommended.isEmpty, (last.activeViewer ?? WidgetSnapshot.load().activeViewer) == model.activeProfile { snapshot.recommended = last.recommended ?? WidgetSnapshot.load().recommended }
        snapshot.save()

        // Картинки качаются один раз и уменьшаются: память у виджета
        // крошечная.
        var wanted: [(URL?, String, Int)] = items.compactMap { item in
            item.progress.item.map {
                (model.images.url($0.backdropPath ?? $0.posterPath, .backdrop), "wide-\($0.kind.rawValue)-\($0.id).jpg", 720)
            }
        }
        wanted += (recommended + saved).map {
            (model.images.url($0.posterPath, .poster), "poster-\($0.kind.rawValue)-\($0.id).jpg", 320)
        }
        var fetched = false
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (source, name, side) in wanted {
            let target = folder.appendingPathComponent(name)
            guard let source, !FileManager.default.fileExists(atPath: target.path) else { continue }
            guard let (data, _) = try? await AppNetwork.session.data(from: source) else { continue }
            if await Task.detached(priority: .utility, operation: { shrink(data, to: target, side: side) }).value { fetched = true }
        }
        // Картинки — по снимку, а не по загруженному сейчас: прежние
        // рекомендации показываются, пока лента не загрузилась, и без
        // постеров стали бы серыми плитками.
        prune(folder, keeping: snapshot.imageFiles)

        var comparable = snapshot
        comparable.entries = snapshot.entries.map {
            .init(key: $0.key, title: $0.title, subtitle: "", fraction: 0, imageFile: $0.imageFile)
        }
        let changed = comparable != last
        last = comparable
        if changed || fetched || Date().timeIntervalSince(lastReload) > 600 {
            lastReload = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private static func poster(_ item: MediaSummary) -> WidgetSnapshot.Poster {
        .init(kind: item.kind.rawValue, tmdb: item.id, title: item.title, imageFile: "poster-\(item.kind.rawValue)-\(item.id).jpg")
    }

    /// Картинки того, чего в виджетах больше нет.
    private static func prune(_ folder: URL, keeping names: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where file.hasSuffix(".jpg") && !names.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    nonisolated private static func shrink(_ data: Data, to target: URL, side: Int) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    private static func subtitle(_ item: ContinueItem) -> String {
        switch item {
        case .resume(let progress):
            if let season = progress.season, let episode = progress.episode {
                return PlaybackBuilder.label(season: season, episode: episode)
            }
            let left = max(1, Int(progress.remaining / 60))
            return left >= 60
                ? String(localized: "Осталось \(left / 60) ч \(left % 60) мин")
                : String(localized: "Осталось \(left) мин")
        case .next(_, let season, let episode):
            return PlaybackBuilder.label(season: season, episode: episode)
        }
    }
}
