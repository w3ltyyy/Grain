import SwiftUI

/// Картинка из сети с заглушкой на время загрузки и при отсутствии.
///
/// Своя загрузка вместо `AsyncImage`: тот ходит мимо сессии приложения и
/// не пользуется её дисковым кэшем, а декодированные картинки держит
/// недолго — лента туда-обратно мигала бы.
public struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    /// Сессия загрузки. Приложение подставляет свою — с кэшем и прокси.
    nonisolated(unsafe) public static var session: URLSession = .shared

    @State private var image: PlatformImage?

    public init(url: URL?, contentMode: ContentMode = .fill) {
        self.url = url
        self.contentMode = contentMode
        // Уже загруженное — сразу, без заглушки на первый кадр.
        self._image = State(initialValue: Self.cached(url))
    }

    public var body: some View {
        // Картинка в overlay, а не в стеке: заполняющее изображение
        // сообщает родителю свой натуральный размер, и широкий кадр
        // растягивал бы всю раскладку.
        Rectangle()
            .fill(GColor.raised)
            .overlay {
                if url == nil {
                    Image(systemName: "film")
                        .font(.title2)
                        .foregroundStyle(GColor.textTertiary)
                }
            }
            .overlay {
                if let image {
                    Image(platformImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                        // Заполняющий кадр выходит за рамку, и обрезка прячет
                        // это только на глаз: нажатия ловились и за рамкой —
                        // карточка «Лучшее совпадение» открывалась от щелчка
                        // по фильтрам над ней.
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { image = nil; return }
        if let cached = ImageMemory.shared.object(forKey: url as NSURL) {
            image = cached
            return
        }
        image = nil
        guard let (data, _) = try? await Self.session.data(from: url),
              let decoded = PlatformImage(data: data) else { return }
        ImageMemory.shared.setObject(decoded, forKey: url as NSURL)
        withAnimation(.easeOut(duration: 0.25)) { image = decoded }
    }

    /// Загружает картинки заранее: постеры барабана, следующий кадр витрины.
    public static func prefetch(_ urls: [URL]) async {
        await withTaskGroup(of: Void.self) { group in
            for url in urls where ImageMemory.shared.object(forKey: url as NSURL) == nil {
                group.addTask {
                    guard let (data, _) = try? await session.data(from: url),
                          let decoded = PlatformImage(data: data) else { return }
                    ImageMemory.shared.setObject(decoded, forKey: url as NSURL)
                }
            }
        }
    }

    /// Картинка по адресу — из памяти или из сети. Для мест, где нужна
    /// своя раскладка: логотип в афише прижат влево, а не по центру.
    public static func image(for url: URL) async -> PlatformImage? {
        if let cached = ImageMemory.shared.object(forKey: url as NSURL) { return cached }
        guard let (data, _) = try? await session.data(from: url),
              let decoded = PlatformImage(data: data) else { return nil }
        ImageMemory.shared.setObject(decoded, forKey: url as NSURL)
        return decoded
    }

    /// Уже загруженная картинка — для мгновенного показа без мигания.
    public static func cached(_ url: URL?) -> PlatformImage? {
        url.flatMap { ImageMemory.shared.object(forKey: $0 as NSURL) }
    }
}

/// Декодированные картинки: при прокрутке туда-обратно декодировать заново
/// незачем.
enum ImageMemory {
    nonisolated(unsafe) static let shared: NSCache<NSURL, PlatformImage> = {
        let cache = NSCache<NSURL, PlatformImage>()
        cache.totalCostLimit = 120 << 20
        return cache
    }()
}
