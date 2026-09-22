import SwiftUI
import GrainCore
import GrainRelease
import GrainTorrent
import GrainPlayer
import GrainLibrary

/// Подготовка к просмотру.
///
/// Единственное место, где видно, почему видео не начинается мгновенно:
/// сначала движок ищет пиров и получает метаданные, потом набирает буфер.
/// Без этого экрана зритель видит чёрный экран и считает, что приложение
/// зависло.
struct PreparationScreen: View {
    let session: WatchSession

    private var candidate: TorrentCandidate { session.candidate }
    private var target: EpisodeTarget? { session.target }
    private var voice: String? { session.voice }

    @Environment(AppModel.self) private var model
    @State private var stage = Stage.connecting
    @State private var torrent: EngineTorrent?
    @State private var layout: MediaLayout?
    @State private var file: TorrentFile?
    @State private var client: TorrServerClient?
    @State private var playing: PlaybackRequest?

    private enum Stage: Equatable {
        case connecting
        case fetchingInfo
        case buffering
        case ready
        case failed(String)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                ProgressRing(progress: torrent?.preloadProgress ?? 0, isIndeterminate: isIndeterminate)
                    .frame(width: 148, height: 148)
                    .padding(.top, 24)

                VStack(spacing: 4) {
                    Text(stageTitle)
                        .font(.headline)
                    Text(stageSubtitle)
                        .font(.footnote)
                        .foregroundStyle(Palette.tertiary)
                        .multilineTextAlignment(.center)
                }

                StatsRow(torrent: torrent)

                if let file {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(text: "Файл")
                        Text(file.name)
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let layout, layout.episodes.count > 1 {
                    EpisodeList(layout: layout, selected: file?.id) { entry in
                        file = entry.video
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        // Кнопка закреплена внизу: в конце прокрутки её не видно ни в
        // горизонтальном положении, ни под длинным списком серий пака.
        .safeAreaInset(edge: .bottom) {
            playButton
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(.ultraThinMaterial)
        }
        .background(Palette.ground)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await start() }
        .task(id: file?.id) { await buffer() }
        .onDisappear(perform: release)
        .fullScreenCover(item: $playing) { request in
            PlayerScreen(request: request)
        }
    }

    /// Для магнита, открытого извне, разобрать качество обычно нечем —
    /// тогда в заголовке имя раздачи.
    private var navigationTitle: String {
        let label = candidate.parsed.shortLabel
        return label.isEmpty ? candidate.title : label
    }

    // MARK: - Кнопка

    private var playButton: some View {
        Button {
            playing = playbackRequest()
        } label: {
            Label(stage == .ready ? "Смотреть" : "Начать всё равно", systemImage: "play.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Palette.lamp.opacity(file == nil ? 0.35 : 1), in: .rect(cornerRadius: 14))
                .foregroundStyle(Palette.onLamp)
        }
        .disabled(file == nil)
    }

    /// Собирает запрос к плееру: видео, внешние дорожки и субтитры.
    ///
    /// Внешние дорожки берутся из раскладки серии — например, перевод
    /// Гоблина отдельным `.ac3` рядом с видео. У фильма субтитры обычно
    /// лежат в раздаче россыпью, и подключаются все.
    private func playbackRequest() -> PlaybackRequest? {
        guard let file, let client, let torrent else { return nil }
        let stream = { (item: TorrentFile) in
            client.streamURL(hash: torrent.hash, fileID: item.id, name: item.name)
        }
        let entry = layout?.episodes.first { $0.video.id == file.id }

        // Звук подписывается папкой, в которой лежит: это и есть название
        // перевода — «Goblin», «LostFilm».
        let audio = (entry?.audioTracks ?? []).map { track in
            LabeledTrack(url: stream(track.file), label: track.label ?? track.file.name)
        }
        let subtitleFiles: [(file: TorrentFile, folder: String?)] = entry.map {
            $0.subtitles.map { ($0.file, $0.label) }
        } ?? torrent.subtitleFiles.map { ($0, nil) }
        let subtitles = subtitleFiles.map { item in
            LabeledTrack(
                url: stream(item.file),
                label: TrackMatcher.subtitleLabel(fileName: item.file.name, folder: item.folder)
            )
        }

        // Серия берётся из раскладки файлов: у магнита, открытого из
        // браузера, цели нет, но номер серии в паке всё равно известен.
        let season = target?.season ?? entry?.season
        let episode = target?.episode ?? entry?.episode
        let saved = model.history.progress(titleKey: session.titleKey, season: season, episode: episode)
        // Продолжаем только на той же раздаче: у другого рипа может быть
        // другой монтаж, и позиция промахнётся.
        let resume = saved?.candidate.infoHash == candidate.infoHash ? saved?.resumePosition : nil

        let title = session.item?.title ?? candidate.title
        let session = self.session
        let model = self.model
        return PlaybackRequest(
            url: stream(file),
            title: entry.map { "\(title) · \($0.label)" } ?? title,
            externalAudio: audio,
            subtitles: subtitles,
            voice: voice,
            resumeAt: resume,
            onProgress: { position, duration in
                model.record(WatchProgress(
                    titleKey: session.titleKey,
                    item: session.item,
                    title: title,
                    season: season,
                    episode: episode,
                    position: position,
                    duration: duration,
                    candidate: session.candidate,
                    voice: session.voice
                ))
            }
        )
    }

    // MARK: - Подписи

    private var isIndeterminate: Bool {
        switch stage {
        case .connecting, .fetchingInfo: true
        default: false
        }
    }

    private var stageTitle: String {
        switch stage {
        case .connecting: "Запускаем движок"
        case .fetchingInfo: "Ищем пиров"
        case .buffering: "Набираем буфер"
        case .ready: "Готово к просмотру"
        case .failed: "Не получилось"
        }
    }

    private var stageSubtitle: String {
        switch stage {
        case .connecting:
            return "Это занимает пару секунд при первом запуске"
        case .fetchingInfo:
            return "Раздача найдена, получаем список файлов"
        case .buffering:
            guard let torrent, torrent.preloadSize > 0 else { return "Начинаем загрузку" }
            let done = Double(torrent.preloadedBytes) / 1_048_576
            let total = Double(torrent.preloadSize) / 1_048_576
            return String(format: "%.0f из %.0f МБ", done, total)
        case .ready:
            return "Буфер набран — можно смотреть без рывков"
        case .failed(let message):
            return message
        }
    }

    // MARK: - Работа с движком

    private func start() async {
        do {
            stage = .connecting
            let client = try await model.engineClient()
            self.client = client

            stage = .fetchingInfo
            let added = try await client.add(link: candidate.magnet, title: candidate.title)
            torrent = added

            // Ждём метаданные, обновляя статистику, чтобы было видно пиров.
            let deadline = Date().addingTimeInterval(120)
            while !Task.isCancelled, Date() < deadline {
                let current = try await client.torrent(hash: added.hash)
                torrent = current
                if current.status.isReady, !current.files.isEmpty { break }
                try await Task.sleep(for: .seconds(1))
            }
            guard let ready = torrent, !ready.files.isEmpty else {
                stage = .failed("За две минуты не нашлось ни одного пира. Попробуйте другую раздачу.")
                return
            }

            let layout = EpisodeMatcher().match(files: ready.files)
            self.layout = layout
            file = episodeFile(in: layout)
                ?? layout.episodes.first?.video
                ?? ready.playableFiles.max { $0.length < $1.length }
            if file == nil {
                stage = .failed("В раздаче нет видеофайлов.")
            }
        } catch is CancellationError {
            return
        } catch let error as TorrServerClient.ClientError {
            stage = .failed(error.message)
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    /// Файл нужной серии. Сезон из раздачи может быть не подписан — тогда
    /// хватает совпадения номера серии.
    private func episodeFile(in layout: MediaLayout) -> TorrentFile? {
        guard let target else { return nil }
        let exact = layout.episodes.first { $0.season == target.season && $0.episode == target.episode }
        let loose = layout.episodes.first { $0.season == nil && $0.episode == target.episode }
        return (exact ?? loose)?.video
    }

    /// Предзагрузка выбранного файла. Перезапускается при смене серии.
    private func buffer() async {
        guard let file, let client, let hash = torrent?.hash else { return }
        stage = .buffering

        // Движок держит запрос предзагрузки открытым до её конца,
        // поэтому он идёт отдельной задачей, а прогресс опрашивается.
        let preload = Task {
            try? await client.preload(hash: hash, fileID: file.id, name: file.name)
        }
        defer { preload.cancel() }

        while !Task.isCancelled {
            guard let current = try? await client.torrent(hash: hash) else { break }
            torrent = current
            if current.preloadSize > 0, current.preloadProgress >= 0.999 {
                stage = .ready
                break
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Выгружает раздачу из памяти, чтобы не греть устройство впустую.
    private func release() {
        guard let client, let hash = torrent?.hash else { return }
        Task { try? await client.drop(hash: hash) }
    }
}

// MARK: - Части экрана

private struct ProgressRing: View {
    let progress: Double
    let isIndeterminate: Bool
    @State private var spin = false

    var body: some View {
        ZStack {
            Circle().stroke(Palette.raised, lineWidth: 9)
            Circle()
                .trim(from: 0, to: isIndeterminate ? 0.25 : max(0.02, progress))
                .stroke(Palette.lamp, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(isIndeterminate && spin ? 270 : -90))
                .animation(
                    isIndeterminate
                        ? .linear(duration: 1).repeatForever(autoreverses: false)
                        : .easeOut(duration: 0.4),
                    value: isIndeterminate ? spin : progress > 0
                )
            if !isIndeterminate {
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText())
            }
        }
        .onAppear { spin = true }
    }
}

private struct StatsRow: View {
    let torrent: EngineTorrent?

    var body: some View {
        HStack {
            stat(speed, "МБ/с")
            stat("\(torrent?.activePeers ?? 0)", "пиров")
            stat("\(torrent?.connectedSeeders ?? 0)", "сидов")
        }
        .padding(.vertical, 12)
        .background(Palette.surface, in: .rect(cornerRadius: 12))
    }

    private var speed: String {
        String(format: "%.1f", (torrent?.downloadSpeed ?? 0) / 1_048_576)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Palette.tertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct EpisodeList: View {
    let layout: MediaLayout
    let selected: Int?
    let onSelect: (EpisodeEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Серии · \(layout.episodes.count)")
            ForEach(layout.episodes.prefix(40)) { entry in
                Button { onSelect(entry) } label: {
                    HStack {
                        Text(entry.label)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(entry.video.id == selected ? Palette.lamp : .primary)
                        Text(entry.video.name)
                            .font(.caption)
                            .foregroundStyle(Palette.tertiary)
                            .lineLimit(1)
                        Spacer()
                        if !entry.audioTracks.isEmpty {
                            Image(systemName: "speaker.wave.2")
                                .font(.caption)
                                .foregroundStyle(Palette.tertiary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        entry.video.id == selected ? Palette.raised : Palette.surface,
                        in: .rect(cornerRadius: 10)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
