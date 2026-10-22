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
                VStack(alignment: .leading, spacing: GSpace.xl) {
                    header
                    if downloads.records.isEmpty {
                        empty
                    } else {
                        summary
                        if !active.isEmpty { group("Качаются", active) }
                        if !finished.isEmpty { group("Готово к просмотру", finished) }
                    }
                }
                .padding(.horizontal, GSpace.gutter)
                .padding(.bottom, GSpace.xxxl)
                .frame(maxWidth: GPlatform.isMac ? 900 : .infinity, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: GPlatform.isMac ? .leading : .center)
                .animation(GMotion.spring, value: downloads.records.map(\.status))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollIndicators(.hidden)
            .debugScrollable()
            .background(GColor.ground)
            .hiddenNavigationBar()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: GSpace.xs) {
            Text("Загрузки")
                .font(.gTitle)
                .tracking(-0.6)
                .foregroundStyle(GColor.textPrimary)
            Text("Кино без интернета — в дороге и в самолёте")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
        }
        .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.l)
    }

    /// Пусто: стопка из трёх кадров, верхний — со стрелкой загрузки.
    private var empty: some View {
        VStack(spacing: GSpace.l) {
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                        .fill(index == 2 ? GColor.raised : GColor.surface)
                        .overlay {
                            RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(GColor.hairline)
                        }
                        .frame(width: 150, height: 86)
                        .rotationEffect(.degrees(Double(index - 1) * 7))
                        .offset(x: CGFloat(index - 1) * 14, y: CGFloat(1 - index) * 6)
                }
                Image(systemName: "arrow.down")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(GColor.textPrimary)
                    .symbolEffect(.bounce, options: .repeat(.periodic(delay: 2.4)))
            }
            .frame(height: 140)
            VStack(spacing: GSpace.s) {
                Text("Кино в дорогу")
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(GColor.textPrimary)
                Text("На экране загрузки фильма нажмите \(Image(systemName: "arrow.down.circle")) — он скачается целиком и будет доступен без интернета.")
                    .font(.gCallout)
                    .foregroundStyle(GColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, GSpace.xxxl)
        .gCard()
        .appear()
    }

    /// Сводка: сколько занято, сколько качается и с какой скоростью.
    private var summary: some View {
        let used = downloads.records.reduce(Int64(0)) { $0 + $1.receivedBytes }
        return HStack(spacing: 0) {
            stat(ByteCountFormatter.string(fromByteCount: used, countStyle: .file), "занято", symbol: "internaldrive")
            Rectangle().fill(GColor.hairline).frame(width: 1, height: 40)
            stat("\(finished.count)", "готово", symbol: "checkmark.circle")
            Rectangle().fill(GColor.hairline).frame(width: 1, height: 40)
            stat(downloads.speed > 0 ? String(format: "%.1f МБ/с", downloads.speed / 1_048_576) : "\(active.count)",
                 downloads.speed > 0 ? "скорость" : "в работе", symbol: "arrow.down")
        }
        .gCard(padding: GSpace.m)
        .overlay(alignment: .bottom) {
            if downloads.activeCount > 0 {
                Text("Качается, пока Grain открыт — экран сам не погаснет")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
                    .offset(y: 24)
            }
        }
        .padding(.bottom, downloads.activeCount > 0 ? GSpace.l : 0)
    }

    private func stat(_ value: String, _ label: String, symbol: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .foregroundStyle(GColor.textPrimary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold))
                Text(label)
            }
            .font(.gCaption)
            .foregroundStyle(GColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func group(_ title: String, _ records: [DownloadRecord]) -> some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text(title).gEyebrowStyle()
            LazyVStack(spacing: GSpace.s) {
                ForEach(records) { record in
                    DownloadRow(record: record, speed: record.status == .downloading ? downloads.speed : 0,
                                action: { primaryAction(record) },
                                onDelete: { withAnimation(Motion.spring) { downloads.delete(record) } })
                        .contentShape(.rect)
                        .onTapGesture { if record.isFinished { play(record) } }
                        .contextMenu {
                            if record.isFinished {
                                Button("Смотреть", systemImage: "play.fill") { play(record) }
                            }
                            Button("Удалить", systemImage: "trash", role: .destructive) {
                                withAnimation(Motion.spring) { downloads.delete(record) }
                            }
                        }
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                                removal: .opacity.combined(with: .scale(scale: 0.96))))
                }
            }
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

/// Строка загрузки: кадр, название, прогресс и кнопка действия.
private struct DownloadRow: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let speed: Double
    let action: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: GSpace.m + 2) {
            RemoteImage(url: model.images.url(record.item?.backdropPath ?? record.item?.posterPath, .backdrop))
                .frame(width: GPlatform.isMac ? 144 : 112, height: GPlatform.isMac ? 81 : 63)
                .clipShape(.rect(cornerRadius: GRadius.m, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: GRadius.m, style: .continuous).strokeBorder(GColor.hairline)
                }
                .overlay(alignment: .bottom) {
                    if !record.isFinished {
                        GProgressBar(record.fraction, tint: .white, track: .white.opacity(0.25))
                            .padding(.horizontal, 7)
                            .padding(.bottom, 6)
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(record.title)
                    .font(.gCardTitle)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                if !record.details.isEmpty {
                    Text(record.details)
                        .font(.gCaption)
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                Text(statusLine)
                    .font(.gCaption.monospacedDigit())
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
            Menu {
                Button("Удалить", systemImage: "trash", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GColor.textTertiary)
                    .frame(width: 28, height: 40)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(GSpace.s + 2)
        .background(GColor.surface, in: .rect(cornerRadius: GRadius.l, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(GColor.hairline)
        }
        .hoverLift(1.01)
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
        case .finished: GColor.positive
        case .failed: GColor.warning
        default: GColor.textTertiary
        }
    }
}

/// Кнопка в духе App Store: кольцо прогресса, внутри — что нажатие сделает.
private struct ActionRing: View {
    let record: DownloadRecord

    var body: some View {
        ZStack {
            if record.isFinished {
                Circle().fill(GColor.primaryFill)
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(GColor.onPrimary)
            } else {
                Circle().stroke(GColor.hairlineStrong, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(0.02, record.fraction))
                    .stroke(GColor.textPrimary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: record.fraction)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: 38, height: 38)
    }

    private var icon: String {
        switch record.status {
        case .downloading, .queued: "pause.fill"
        case .failed: "arrow.clockwise"
        default: "arrow.down"
        }
    }
}
