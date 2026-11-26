import SwiftUI
import GrainRelease
import GrainLibrary
import GrainPlayer

/// Скачанное для просмотра без интернета.
///
/// Сверху — то, что качается сейчас, широкой карточкой; очередь под ней —
/// строками. Готовое собрано по тайтлам: сериал — одна плитка, серии
/// внутри неё.
struct DownloadsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var opened: Group?

    private var downloads: DownloadManager { model.downloads }

    /// Детскому зрителю — только дозволенное, в том числе из скачанного
    /// другими.
    private var records: [DownloadRecord] { downloads.records.filter { model.isVisible($0.item) } }

    private var queue: [DownloadRecord] {
        records.filter { !$0.isFinished }.sorted { $0.createdAt < $1.createdAt }
    }
    private var current: DownloadRecord? { queue.first { $0.status == .downloading } ?? queue.first }

    /// Готовое, собранное по тайтлам: свежее — первым.
    struct Group: Identifiable, Equatable {
        let id: String
        let records: [DownloadRecord]

        var title: String { records[0].title }
        var isShow: Bool { records.contains { $0.episode != nil } }
        var bytes: Int64 { records.reduce(0) { $0 + $1.totalBytes } }
        var artPath: String? { records[0].item?.backdropPath ?? records[0].item?.posterPath }
    }

    private var groups: [Group] {
        Dictionary(grouping: records.filter(\.isFinished), by: \.titleKey)
            .map { key, list in
                Group(id: key, records: list.sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) })
            }
            .sorted { ($0.records.map(\.createdAt).max() ?? .distantPast) > ($1.records.map(\.createdAt).max() ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.section) {
                    VStack(alignment: .leading, spacing: GSpace.l) {
                        Text("Загрузки")
                            .font(.gTitle)
                            .tracking(-0.6)
                            .foregroundStyle(GColor.textPrimary)
                            .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.l)
                        StorageMeter(active: downloads.activeCount > 0)
                    }
                    if records.isEmpty {
                        empty
                    } else {
                        if !queue.isEmpty { queueSection }
                        if !groups.isEmpty { finishedSection }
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
        .growingPanel(item: $opened, source: opened.map { "group-\($0.id)" }, width: 600, height: 700) { group in
            DownloadedShowSheet(titleKey: group.id)
        }
    }

    /// Пусто — одна строка и действие.
    private var empty: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            Text("Загруженные фильмы и серии доступны без интернета.")
                .font(.system(size: 16))
                .foregroundStyle(GColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            GButton(String(localized: "Найти"), symbol: "magnifyingglass", variant: .primary, size: .large) {
                model.selectedTab = "search"
            }
            if !model.watchlist.items.isEmpty {
                GShelf(String(localized: "Буду смотреть")) {
                    ForEach(model.watchlist.items.prefix(12)) { item in
                        NavigationLink(value: Route.title(item)) {
                            PosterCard(item: item, images: model.images, width: GSize.posterSmall)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, -GSpace.gutter)
                .padding(.top, GSpace.l)
            }
        }
        .appear()
    }

    // MARK: - Очередь

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            HStack {
                Text("Загружается")
                    .font(.gSection)
                    .foregroundStyle(GColor.textPrimary)
                Spacer()
                if queue.count > 1 {
                    GButton(downloads.activeCount > 0 ? String(localized: "Приостановить") : String(localized: "Продолжить"),
                            symbol: downloads.activeCount > 0 ? "pause.fill" : "arrow.down",
                            variant: .secondary, size: .small) {
                        downloads.activeCount > 0 ? downloads.pauseAll() : downloads.resumeAll()
                    }
                    .fixedSize()
                }
            }
            if let hold = downloads.hold {
                Label(hold.message, systemImage: hold == .offline ? "wifi.slash" : "wifi")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GColor.warning)
                    .transition(.opacity)
            }
            if let current {
                ActiveDownloadCard(
                    record: current,
                    hold: downloads.hold,
                    action: { primaryAction(current) }
                )
                .id(current.id)
                .contextMenu { deleteButton(current) }
                .transition(.opacity.combined(with: .offset(y: 10)))
            }
            let rest = queue.filter { $0.id != current?.id }
            if !rest.isEmpty {
                VStack(spacing: 2) {
                    ForEach(rest) { record in
                        QueueRow(record: record, hold: downloads.hold) { primaryAction(record) }
                            .contextMenu { deleteButton(record) }
                            .transition(.opacity)
                    }
                }
                .padding(.vertical, 6)
                .background(GColor.surface, in: .rect(cornerRadius: GRadius.xl, style: .continuous))
            }
        }
    }

    // MARK: - Готово

    private var finishedSection: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text("Загружено")
                .font(.gSection)
                .foregroundStyle(GColor.textPrimary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: GPlatform.isMac ? 220 : 160), spacing: GSpace.m, alignment: .top)],
                      spacing: GSpace.l) {
                ForEach(groups) { group in
                    Button { open(group) } label: {
                        FinishedCard(group: group, progress: progress(of: group))
                            .panelSource("group-\(group.id)")
                    }
                    .buttonStyle(.pressable(scale: 0.97))
                    .contextMenu {
                        if !group.isShow { Button("Смотреть", systemImage: "play.fill") { open(group) } }
                        if let item = group.records[0].item {
                            NavigationLink(value: Route.title(item)) { Label("О фильме", systemImage: "info.circle") }
                        }
                        Button("Удалить", systemImage: "trash", role: .destructive) {
                            withAnimation(Motion.spring) { downloads.delete(group.records) }
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
        }
    }

    private func open(_ group: Group) {
        if group.isShow {
            opened = group
        } else {
            model.player.play(PlaybackBuilder.local(group.records[0], model: model))
        }
    }

    private func progress(of group: Group) -> WatchProgress? {
        guard !group.isShow else { return nil }
        return model.history.progress(titleKey: group.id, season: nil, episode: nil)
    }

    private func deleteButton(_ record: DownloadRecord) -> some View {
        Button("Удалить", systemImage: "trash", role: .destructive) {
            withAnimation(Motion.spring) { downloads.delete(record) }
        }
    }

    private func primaryAction(_ record: DownloadRecord) {
        switch record.status {
        case .finished: model.player.play(PlaybackBuilder.local(record, model: model))
        case .downloading, .queued: downloads.pause(record)
        case .paused, .failed: downloads.resume(record)
        }
    }
}

/// Память устройства толстой полосой: сколько заняли загрузки и сколько
/// ещё свободно — сразу видно, влезет ли следующий фильм.
private struct StorageMeter: View {
    @Environment(AppModel.self) private var model
    let active: Bool

    private var used: Int64 {
        model.downloads.records.reduce(Int64(0)) { $0 + model.downloads.fresh($1).receivedBytes }
    }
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

/// Качающееся сейчас — широкой карточкой: кадр, название на нём, толстая
/// полоса, процент крупно, скорость и сколько осталось.
private struct ActiveDownloadCard: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let hold: DownloadManager.Hold?
    let action: () -> Void
    /// Ход загрузки — свой, чтобы список вокруг не перерисовывался.
    private var live: DownloadRecord { model.downloads.fresh(record) }
    private var speed: Double { record.status == .downloading ? model.downloads.speed : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: model.images.url(record.item?.backdropPath ?? record.item?.posterPath, .backdrop))
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: GPlatform.isMac ? 260 : 190)
                    .clipped()
                    .overlay {
                        LinearGradient(colors: [.clear, GColor.surface], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .font(.system(size: 22, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                    if !record.details.isEmpty {
                        Text(record.details)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(GColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, GSpace.l)
            }
            .overlay(alignment: .topTrailing) {
                Button(action: action) {
                    Image(systemName: DownloadIcon.action(record))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.5), in: .circle)
                }
                .buttonStyle(.pressable(scale: 0.88))
                .padding(GSpace.m)
                .accessibilityLabel(record.isActive ? "Пауза" : "Продолжить")
            }

            VStack(alignment: .leading, spacing: GSpace.s + 2) {
                HStack(alignment: .lastTextBaseline) {
                    HStack(alignment: .lastTextBaseline, spacing: 3) {
                        Text("\(Int(live.fraction * 100))")
                            .font(.system(size: 28, weight: .bold).monospacedDigit())
                            .contentTransition(.numericText(value: live.fraction))
                        Text("%").font(.system(size: 15, weight: .semibold))
                    }
                    Spacer()
                    Text(DownloadText.status(live, speed: speed, hold: hold))
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(DownloadIcon.isFailed(record) ? GColor.warning : GColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .contentTransition(.numericText())
                }
                .foregroundStyle(GColor.textPrimary)
                GProgressBar(live.fraction, tint: record.status == .downloading ? GColor.textPrimary : GColor.textTertiary, height: 8)
                    .animation(.smooth(duration: 0.6), value: live.fraction)
            }
            .padding(GSpace.l)
        }
        .background(GColor.surface)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }
}

/// Ждущее в очереди — строкой: постер, название, состояние и кнопка.
private struct QueueRow: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let hold: DownloadManager.Hold?
    let action: () -> Void
    /// Ход загрузки — свой, чтобы список вокруг не перерисовывался.
    private var live: DownloadRecord { model.downloads.fresh(record) }

    var body: some View {
        HStack(spacing: GSpace.m) {
            RemoteImage(url: model.images.url(record.item?.posterPath ?? record.item?.backdropPath, .posterSmall))
                .frame(width: 40, height: 60)
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                if !record.details.isEmpty {
                    Text(record.details)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                Text(DownloadText.status(live, speed: 0, hold: hold))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(DownloadIcon.isFailed(record) ? GColor.warning : GColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: GSpace.s)
            Button(action: action) {
                Image(systemName: DownloadIcon.action(record))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 38, height: 38)
                    .background(GColor.raised, in: .circle)
            }
            .buttonStyle(.pressable(scale: 0.88))
            .accessibilityLabel(record.isActive ? "Пауза" : "Продолжить")
        }
        .padding(.horizontal, GSpace.m)
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}

private enum DownloadIcon {
    static func isFailed(_ record: DownloadRecord) -> Bool {
        if case .failed = record.status { return true }
        return false
    }

    static func action(_ record: DownloadRecord) -> String {
        switch record.status {
        case .downloading, .queued: "pause.fill"
        case .failed: "arrow.clockwise"
        default: "arrow.down"
        }
    }
}

/// Готовое — кадром 16:9: у фильма размер и полоса просмотра, у сериала —
/// сколько серий на устройстве.
private struct FinishedCard: View {
    @Environment(AppModel.self) private var model
    let group: DownloadsScreen.Group
    let progress: WatchProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { RemoteImage(url: model.images.url(group.artPath, .backdrop)).aspectRatio(contentMode: .fill) }
                .clipShape(.rect(cornerRadius: GRadius.l, style: .continuous))
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.fraction > 0.01 {
                        GProgressBar(progress.fraction, tint: .white, track: .white.opacity(0.3), height: 4)
                            .padding(.horizontal, GSpace.s)
                            .padding(.bottom, GSpace.s)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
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
        .hoverLift(1.02)
    }

    private var detail: String {
        let size = DownloadText.size(group.bytes)
        guard group.isShow else { return size }
        let count = group.records.count
        return "\(count) \(Plural.form(count, "серия", "серии", "серий")) · \(size)"
    }
}

/// Серии сериала на устройстве: смотреть и удалять по одной или все.
private struct DownloadedShowSheet: View {
    @Environment(AppModel.self) private var model
    private let close = DismissSurface()
    let titleKey: String

    private static var frameHeight: CGFloat { GPlatform.isMac ? 200 : 172 }
    @State private var scrollY: CGFloat = 0

    private var records: [DownloadRecord] {
        model.downloads.records(titleKey: titleKey).filter(\.isFinished)
            .sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.l) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(records.first?.title ?? "")
                        .font(.system(size: 26, weight: .bold))
                        .tracking(-0.6)
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(2)
                    Text(DownloadText.size(records.reduce(0) { $0 + $1.totalBytes }))
                        .font(.system(size: 15, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: Self.frameHeight, alignment: .bottomLeading)
                VStack(spacing: 2) {
                    ForEach(records) { record in row(record) }
                }
                .padding(.horizontal, -10)
                GButton(String(localized: "Удалить все"), symbol: "trash.fill", variant: .destructive, size: .large, fullWidth: true) {
                    let doomed = records
                    close()
                    withAnimation(Motion.spring) { model.downloads.delete(doomed) }
                }
            }
            .padding(.horizontal, GSpace.l + 4)
            .padding(.bottom, GSpace.xl)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            scrollY = y
        }
        .background(alignment: .top) {
            SheetFrame(url: model.images.url(records.first?.item?.backdropPath, .backdropLarge),
                       height: Self.frameHeight, scrollY: scrollY)
        }
        .background(GColor.surface)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(GColor.surface)
        .closableSheet(width: 600, height: 620)
        // Удалили последнюю — показывать нечего.
        .onChange(of: records.isEmpty) { _, gone in if gone { close() } }
    }

    private func row(_ record: DownloadRecord) -> some View {
        let progress = model.history.progress(titleKey: titleKey, season: record.season, episode: record.episode)
        return HStack(spacing: GSpace.m) {
            Button {
                close()
                model.player.play(PlaybackBuilder.local(record, model: model))
            } label: {
                HStack(spacing: GSpace.m) {
                    Image(systemName: progress?.isFinished == true ? "checkmark" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(GColor.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(GColor.raised, in: .circle)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.details)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GColor.textPrimary)
                            .lineLimit(1)
                        Text([record.voice.map(VoiceIdentity.display), DownloadText.size(record.totalBytes)].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(GColor.textSecondary)
                            .lineLimit(1)
                        if let progress, !progress.isFinished, progress.fraction > 0.01 {
                            GProgressBar(progress.fraction, height: 3).frame(maxWidth: 160)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressable(scale: 0.98))
            Button {
                withAnimation(Motion.spring) { model.downloads.delete(record) }
            } label: {
                Image(systemName: "trash.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GColor.textSecondary)
                    .frame(width: 38, height: 38)
                    .contentShape(.circle)
            }
            .buttonStyle(.pressable(scale: 0.88))
            .accessibilityLabel("Удалить")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}
