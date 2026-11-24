import SwiftUI
import GrainLibrary
import GrainPlayer

/// Скачанное для просмотра без интернета.
struct DownloadsScreen: View {
    @Environment(AppModel.self) private var model

    private var downloads: DownloadManager { model.downloads }

    private var sorted: [DownloadRecord] { downloads.records.sorted { $0.createdAt > $1.createdAt } }
    private var active: [DownloadRecord] { sorted.filter { !$0.isFinished } }
    private var finished: [DownloadRecord] { sorted.filter(\.isFinished) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.section) {
                    VStack(alignment: .leading, spacing: GSpace.l) {
                        header
                        StorageMeter(used: used, active: downloads.activeCount > 0)
                    }
                    if downloads.records.isEmpty {
                        empty
                    } else {
                        if !active.isEmpty { activeSection }
                        if !finished.isEmpty { finishedSection }
                    }
                }
                .padding(.horizontal, GSpace.gutter)
                .padding(.bottom, GSpace.xxxl)
                .frame(maxWidth: GPlatform.isMac ? 1000 : .infinity, alignment: .leading)
                // На Mac колонка — посередине окна.
                .frame(maxWidth: .infinity)
                .animation(GMotion.spring, value: downloads.records.map(\.status))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollIndicators(.hidden)
            .debugScrollable()
            .background(GColor.ground)
            .hiddenNavigationBar()
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
            }
        }
    }

    private var used: Int64 { downloads.records.reduce(Int64(0)) { $0 + $1.receivedBytes } }

    private var header: some View {
        Text("Загрузки")
            .font(.gTitle)
            .tracking(-0.6)
            .foregroundStyle(GColor.textPrimary)
            .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.l)
    }

    /// Пусто — одна строка и действие.
    private var empty: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text("Скачанное смотрится без интернета — в дороге и в самолёте. Скачать можно на экране подготовки фильма: кнопка \(Image(systemName: "arrow.down.circle")) вверху.")
                .font(.system(size: 15))
                .foregroundStyle(GColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            GButton("Найти фильм", symbol: "magnifyingglass", variant: .secondary) {
                model.selectedTab = "search"
            }
            // Пусто, но список «Буду смотреть» есть — из него и предлагаем.
            if !model.watchlist.items.isEmpty {
                GShelf("Взять в дорогу", subtitle: "Из «Буду смотреть»") {
                    ForEach(model.watchlist.items.prefix(12)) { item in
                        NavigationLink(value: Route.title(item)) {
                            PosterCard(item: item, images: model.images, width: GSize.posterSmall)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, -GSpace.gutter)
                .padding(.top, GSpace.xl)
            }
        }
        .appear()
    }

    // MARK: - Качаются

    private var activeSection: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            sectionTitle("Качаются", detail: downloads.activeCount > 0 ? "пока Grain открыт — экран не погаснет" : nil)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: GPlatform.isMac ? 420 : 300), spacing: GSpace.m)],
                      spacing: GSpace.m) {
                ForEach(active) { record in
                    ActiveDownloadCard(
                        record: record,
                        speed: record.status == .downloading ? downloads.speed : 0,
                        action: { primaryAction(record) }
                    )
                    .contextMenu { deleteButton(record) }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                            removal: .opacity.combined(with: .scale(scale: 0.96))))
                }
            }
        }
    }

    // MARK: - Готово

    private var finishedSection: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            sectionTitle("Готово к просмотру", detail: "\(finished.count) · \(ByteCountFormatter.string(fromByteCount: finished.reduce(0) { $0 + $1.totalBytes }, countStyle: .file))")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: GPlatform.isMac ? 220 : 160), spacing: GSpace.m, alignment: .top)],
                      spacing: GSpace.l) {
                ForEach(finished) { record in
                    Button { play(record) } label: {
                        FinishedDownloadCard(
                            record: record,
                            progress: model.history.progress(titleKey: record.titleKey, season: record.season, episode: record.episode)
                        )
                    }
                    .buttonStyle(.pressable(scale: 0.97))
                    .contextMenu {
                        Button("Смотреть", systemImage: "play.fill") { play(record) }
                        deleteButton(record)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
        }
    }

    private func sectionTitle(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.gSection)
                .foregroundStyle(GColor.textPrimary)
            if let detail {
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(GColor.textSecondary)
            }
        }
    }

    private func deleteButton(_ record: DownloadRecord) -> some View {
        Button("Удалить", systemImage: "trash", role: .destructive) {
            withAnimation(Motion.spring) { downloads.delete(record) }
        }
    }

    private func primaryAction(_ record: DownloadRecord) {
        switch record.status {
        case .finished: play(record)
        case .downloading, .queued: downloads.pause(record)
        case .paused, .failed: downloads.resume(record)
        }
    }

    // MARK: - Просмотр

    private func play(_ record: DownloadRecord) {
        model.player.play(request(for: record))
    }

    /// Запрос к плееру для локального файла. Позиция общая с онлайн-
    /// просмотром той же раздачи: начали в сети — досмотрите в самолёте.
    private func request(for record: DownloadRecord) -> PlaybackRequest {
        let saved = model.history.progress(titleKey: record.titleKey, season: record.season, episode: record.episode)
        let resume = saved?.candidate.infoHash == record.candidate.infoHash ? saved?.resumePosition : nil
        let model = self.model
        return PlaybackRequest(
            url: downloads.localURL(record),
            title: record.title,
            item: record.item,
            titleKey: record.titleKey,
            season: record.season,
            episode: record.episode,
            voice: record.voice,
            resumeAt: resume,
            next: nextDownloaded(after: record).map { next in
                NextUp(label: next.episode.map { PlaybackBuilder.label(season: next.season, episode: $0) }) {
                    request(for: next)
                }
            },
            onProgress: { [weak model] position, duration in
                model?.record(WatchProgress(
                    titleKey: record.titleKey,
                    item: record.item,
                    title: record.title,
                    season: record.season,
                    episode: record.episode,
                    position: position,
                    duration: duration,
                    candidate: record.candidate,
                    voice: record.voice
                ))
            }
        )
    }

    /// Следующая серия, если она тоже скачана.
    private func nextDownloaded(after record: DownloadRecord) -> DownloadRecord? {
        guard let season = record.season, let episode = record.episode else { return nil }
        return downloads.records.first {
            $0.isFinished && $0.titleKey == record.titleKey
                && $0.season == season && $0.episode == episode + 1
        }
    }
}

/// Память устройства толстой полосой: сколько заняли загрузки и сколько
/// ещё свободно — сразу видно, влезет ли следующий фильм.
private struct StorageMeter: View {
    let used: Int64
    let active: Bool
    @State private var capacity: (free: Int64, total: Int64)?

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ByteCountFormatter.string(fromByteCount: used, countStyle: .file))
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .foregroundStyle(GColor.textPrimary)
                    .contentTransition(.numericText())
                Text("в загрузках")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
                Spacer(minLength: 0)
                if let capacity {
                    Text("свободно \(ByteCountFormatter.string(fromByteCount: capacity.free, countStyle: .file))")
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                }
            }
            GeometryReader { proxy in
                let total = Double(max(1, capacity?.total ?? max(used, 1)))
                let free = Double(capacity?.free ?? 0)
                let other = max(0, total - free - Double(used))
                HStack(spacing: 3) {
                    // Своё — ярко, остальное на диске — тускло, свободное — дорожка.
                    Capsule().fill(GColor.textPrimary)
                        .frame(width: max(8, proxy.size.width * Double(used) / total))
                    Capsule().fill(GColor.textPrimary.opacity(0.25))
                        .frame(width: max(0, proxy.size.width * other / total - 3))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .background(GColor.raised, in: .capsule)
            }
            .frame(height: 10)
            .animation(.smooth, value: used)
        }
        .task(id: active) {
            capacity = Self.readCapacity()
            // Пока качается — обновляем раз в несколько секунд.
            while active, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                capacity = Self.readCapacity()
            }
        }
    }

    static func readCapacity() -> (free: Int64, total: Int64)? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity
        else { return nil }
        return (free, Int64(total))
    }
}

/// Качающееся — широкой карточкой: кадр, название на нём, толстая полоса,
/// процент крупно, скорость и сколько осталось. Пауза — кругом на кадре.
private struct ActiveDownloadCard: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let speed: Double
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: model.images.url(record.item?.backdropPath ?? record.item?.posterPath, .backdrop))
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: GPlatform.isMac ? 200 : 170)
                    .clipped()
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !record.details.isEmpty {
                        Text(record.details)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .padding(GSpace.l)
            }
            .overlay(alignment: .topTrailing) {
                Button(action: action) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: .circle)
                }
                .buttonStyle(.pressable(scale: 0.88))
                .padding(GSpace.m)
                .accessibilityLabel(record.status == .downloading || record.status == .queued ? "Пауза" : "Продолжить")
            }

            VStack(alignment: .leading, spacing: GSpace.s) {
                HStack(alignment: .lastTextBaseline) {
                    HStack(alignment: .lastTextBaseline, spacing: 3) {
                        Text("\(Int(record.fraction * 100))")
                            .font(.system(size: 28, weight: .bold).monospacedDigit())
                            .contentTransition(.numericText(value: record.fraction))
                        Text("%").font(.system(size: 15, weight: .semibold))
                    }
                    Spacer()
                    Text(statusLine)
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .contentTransition(.numericText())
                }
                .foregroundStyle(GColor.textPrimary)
                GProgressBar(record.fraction, tint: record.status == .downloading ? GColor.textPrimary : GColor.textTertiary, height: 8)
                    .animation(.smooth(duration: 0.6), value: record.fraction)
            }
            .padding(GSpace.l)
        }
        .background(GColor.surface)
        .clipShape(.rect(cornerRadius: GRadius.xl, style: .continuous))
    }

    private var icon: String {
        switch record.status {
        case .downloading, .queued: "pause.fill"
        case .failed: "arrow.clockwise"
        default: "arrow.down"
        }
    }

    /// «2,4 МБ/с · ещё ~6 мин», «Пауза · 1,2 из 8 ГБ».
    private var statusLine: String {
        let total = ByteCountFormatter.string(fromByteCount: record.totalBytes, countStyle: .file)
        let received = ByteCountFormatter.string(fromByteCount: record.receivedBytes, countStyle: .file)
        switch record.status {
        case .downloading:
            guard speed > 0 else { return "\(received) из \(total)" }
            let left = Double(max(0, record.totalBytes - record.receivedBytes)) / speed
            let rate = String(format: "%.1f МБ/с", speed / 1_048_576).replacingOccurrences(of: ".", with: ",")
            return "\(rate) · ещё \(Self.duration(left))"
        case .queued: return "В очереди · \(received) из \(total)"
        case .paused: return "Пауза · \(received) из \(total)"
        case .failed(let message): return message
        case .finished: return total
        }
    }

    private var statusColor: Color {
        if case .failed = record.status { return GColor.warning }
        return GColor.textSecondary
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 1 { return "меньше минуты" }
        if minutes < 60 { return "~\(minutes) мин" }
        return "~\(minutes / 60) ч \(minutes % 60) мин"
    }
}

/// Готовое — кадром 16:9 с названием и размером; начатое — с полосой
/// просмотра на кадре.
private struct FinishedDownloadCard: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let progress: WatchProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            RemoteImage(url: model.images.url(record.item?.backdropPath ?? record.item?.posterPath, .backdrop))
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipShape(.rect(cornerRadius: GRadius.l, style: .continuous))
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.fraction > 0.01 {
                        GProgressBar(progress.fraction, tint: .white, track: .white.opacity(0.3), height: 4)
                            .padding(.horizontal, GSpace.s)
                            .padding(.bottom, GSpace.s)
                    }
                }
                .overlay(alignment: .topLeading) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white, .black.opacity(0.45))
                        .padding(GSpace.s)
                        .accessibilityHidden(true)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .contentShape(.rect)
    }

    private var detail: String {
        var parts: [String] = []
        if let season = record.season, let episode = record.episode { parts.append("S\(season)E\(episode)") }
        parts.append(ByteCountFormatter.string(fromByteCount: record.totalBytes, countStyle: .file))
        if let progress, progress.isFinished { parts.append("досмотрено") }
        return parts.joined(separator: " · ")
    }
}
