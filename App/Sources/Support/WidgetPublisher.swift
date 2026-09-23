import UIKit
import WidgetKit
import GrainLibrary

/// Кладёт «Продолжить просмотр» в общую с виджетом папку.
///
/// Позиция сохраняется раз в десять секунд, а виджет так часто
/// перерисовывать незачем: он обновляется, когда меняется список тайтлов,
/// и не чаще раза в десять минут, пока идёт просмотр.
@MainActor
enum WidgetPublisher {
    private static var lastKeys: [String] = []
    private static var lastReload = Date.distantPast

    static func publish(model: AppModel) {
        guard let folder = WidgetSnapshot.folder else { return }
        let items = model.history.continueWatching(limit: 3)
        let entries = items.map { item -> WidgetSnapshot.Entry in
            let progress = item.progress
            return WidgetSnapshot.Entry(
                key: progress.titleKey,
                title: progress.item?.title ?? progress.title,
                subtitle: subtitle(item),
                fraction: { if case .resume = item { return progress.fraction } else { return 0 } }(),
                imageFile: progress.item.map { "\($0.kind.rawValue)-\($0.id).jpg" }
            )
        }
        WidgetSnapshot(entries: entries, accent: AccentTheme.current.hex.dark).save()

        // Кадры качаются один раз и уменьшаются: виджету не нужны
        // полноразмерные картинки, а память у него крошечная.
        let missing = items.compactMap { item -> (URL, URL)? in
            guard let summary = item.progress.item,
                  let source = model.images.url(summary.backdropPath ?? summary.posterPath, .backdrop)
            else { return nil }
            let target = folder.appendingPathComponent("\(summary.kind.rawValue)-\(summary.id).jpg")
            return FileManager.default.fileExists(atPath: target.path) ? nil : (source, target)
        }

        let keys = entries.map(\.key) + [AccentTheme.current.rawValue]
        let changed = keys != lastKeys
        Task {
            for (source, target) in missing {
                guard let (data, _) = try? await AppNetwork.session.data(from: source),
                      let image = UIImage(data: data) else { continue }
                let scale = 600 / max(1, image.size.width)
                let size = CGSize(width: 600, height: image.size.height * scale)
                let resized = UIGraphicsImageRenderer(size: size).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                try? resized.jpegData(compressionQuality: 0.8)?.write(to: target, options: .atomic)
            }
            if changed || !missing.isEmpty || Date().timeIntervalSince(lastReload) > 600 {
                lastReload = Date()
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
            }
        }
        lastKeys = keys
    }

    private static func subtitle(_ item: ContinueItem) -> String {
        switch item {
        case .resume(let progress):
            if let season = progress.season, let episode = progress.episode {
                return "Сезон \(season) · Серия \(episode)"
            }
            let left = Int(progress.remaining / 60)
            return left >= 60 ? "Осталось \(left / 60) ч \(left % 60) мин" : "Осталось \(max(1, left)) мин"
        case .next(_, let season, let episode):
            return "Далее: сезон \(season), серия \(episode)"
        }
    }
}
