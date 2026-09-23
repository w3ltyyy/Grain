import SwiftUI
import GrainLibrary
import GrainPlayer

/// Скачанное для просмотра без интернета.
struct DownloadsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var playing: PlaybackRequest?

    private var downloads: DownloadManager { model.downloads }

    var body: some View {
        NavigationStack {
            Group {
                if downloads.records.isEmpty {
                    empty
                } else {
                    list
                }
            }
            .background(Palette.ground)
            .navigationTitle("Загрузки")
            .fullScreenCover(item: $playing) { request in
                PlayerScreen(request: request)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Palette.accent.opacity(0.15))
                    .frame(width: 110, height: 110)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Palette.accentGradient)
            }
            Text("Кино в дорогу")
                .font(.title2.weight(.bold))
            Text("На экране загрузки фильма нажмите \(Image(systemName: "arrow.down.circle")) — он скачается целиком и будет доступен без интернета.")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appear()
    }

    private var list: some View {
        List {
            if downloads.activeCount > 0 {
                Label("Качается, пока Grain открыт — экран сам не погаснет", systemImage: "bolt.fill")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(downloads.records.sorted { $0.createdAt > $1.createdAt }) { record in
                DownloadRow(record: record, speed: record.status == .downloading ? downloads.speed : 0) {
                    primaryAction(record)
                }
                .contentShape(.rect)
                .onTapGesture { if record.isFinished { play(record) } }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .swipeActions {
                    Button(role: .destructive) {
                        withAnimation(Motion.spring) { downloads.delete(record) }
                    } label: {
                        Label("Удалить", systemImage: "trash")
                    }
                }
                .contextMenu {
                    if record.isFinished {
                        Button("Смотреть", systemImage: "play.fill") { play(record) }
                    }
                    Button("Удалить", systemImage: "trash", role: .destructive) {
                        withAnimation(Motion.spring) { downloads.delete(record) }
                    }
                }
            }
            footer
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .animation(Motion.spring, value: downloads.records.map(\.status))
    }

    private var footer: some View {
        let used = downloads.records.reduce(Int64(0)) { $0 + $1.receivedBytes }
        return Text("Занято \(ByteCountFormatter.string(fromByteCount: used, countStyle: .file))")
            .font(.caption)
            .foregroundStyle(Palette.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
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
        playing = request(for: record)
    }

    /// Запрос к плееру для локального файла. Позиция общая с онлайн-
    /// просмотром той же раздачи: начали в сети — досмотрите в самолёте.
    private func request(for record: DownloadRecord) -> PlaybackRequest {
        let saved = model.history.progress(titleKey: record.titleKey, season: record.season, episode: record.episode)
        let resume = saved?.candidate.infoHash == record.candidate.infoHash ? saved?.resumePosition : nil
        let episodeLabel = record.season.flatMap { s in record.episode.map { " · S\(s)E\($0)" } } ?? ""
        let model = self.model
        return PlaybackRequest(
            url: downloads.localURL(record),
            title: record.title + episodeLabel,
            voice: record.voice,
            resumeAt: resume,
            next: nextDownloaded(after: record).map { next in
                NextUp(label: next.season.flatMap { s in next.episode.map { "Сезон \(s), серия \($0)" } }) {
                    playing = request(for: next)
                }
            },
            onProgress: { position, duration in
                model.record(WatchProgress(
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

/// Строка загрузки: кадр, название, прогресс и кнопка действия.
private struct DownloadRow: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let speed: Double
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            CatalogImage(url: model.images.url(record.item?.backdropPath ?? record.item?.posterPath, .backdrop))
                .frame(width: 112, height: 64)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottom) {
                    if !record.isFinished {
                        ProgressBar(fraction: record.fraction)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 5)
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(record.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if !record.details.isEmpty {
                    Text(record.details)
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                Text(statusLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(statusColor)
                    .lineLimit(2)
                    .contentTransition(.numericText())
                    .animation(Motion.spring, value: statusLine)
            }
            Spacer(minLength: 0)

            Button(action: action) {
                ActionRing(record: record)
            }
            .buttonStyle(.pressable(scale: 0.88))
        }
        .padding(12)
        .background(Palette.surface, in: .rect(cornerRadius: 18, style: .continuous))
    }

    private var statusLine: String {
        let total = ByteCountFormatter.string(fromByteCount: record.totalBytes, countStyle: .file)
        let received = ByteCountFormatter.string(fromByteCount: record.receivedBytes, countStyle: .file)
        switch record.status {
        case .finished:
            return "Готово · \(total)"
        case .downloading:
            let rate = speed > 0 ? " · " + String(format: "%.1f МБ/с", speed / 1_048_576) : ""
            return "\(Int(record.fraction * 100))% · \(received) из \(total)\(rate)"
        case .queued:
            return "В очереди · \(received) из \(total)"
        case .paused:
            return "Пауза · \(received) из \(total)"
        case .failed(let message):
            return message
        }
    }

    private var statusColor: Color {
        switch record.status {
        case .finished: Palette.seed
        case .failed: Palette.warn
        default: Palette.tertiary
        }
    }
}

/// Кнопка в духе App Store: кольцо прогресса, внутри — что нажатие сделает.
private struct ActionRing: View {
    let record: DownloadRecord

    var body: some View {
        ZStack {
            if record.isFinished {
                Circle().fill(Palette.accentGradient)
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.onAccent)
            } else {
                Circle().stroke(Palette.raised, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.02, record.fraction))
                    .stroke(Palette.accentGradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: record.fraction)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.accent)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: 40, height: 40)
    }

    private var icon: String {
        switch record.status {
        case .downloading, .queued: "pause.fill"
        case .failed: "arrow.clockwise"
        default: "arrow.down"
        }
    }
}
