import SwiftUI
import GrainCore
import GrainRelease
import GrainTorrent
import GrainPlayer
import GrainLibrary

/// Подготовка к просмотру.
///
/// Кадр фильма во весь экран, медленно наплывающий, под зерном плёнки;
/// снизу — название, тонкий луч прогресса и одна строка о том, что
/// происходит. Цифры про пиров и скорость — мелко, для любопытных. Когда
/// буфер набран, фильм запускается сам: нажимать ничего не нужно.
struct PreparationScreen: View {
    let session: WatchSession

    private var candidate: TorrentCandidate { session.candidate }
    /// Серия, которую смотрим сейчас. После автоперехода к следующей
    /// серии пака она уже не та, с которой экран открылся.
    private var target: EpisodeTarget? { current ?? session.target }
    private var voice: String? { session.voice }

    @Environment(AppModel.self) private var model
    @State private var stage = Stage.connecting
    @State private var torrent: EngineTorrent?
    @State private var layout: MediaLayout?
    @State private var file: TorrentFile?
    @State private var client: TorrServerClient?
    @State private var playing: PlaybackRequest?
    @State private var attempt = 0
    /// Фильм уже запускался сам — после возврата из плеера повторно не стартуем.
    @State private var autoStarted = false
    @State private var current: EpisodeTarget?
    /// Следующая серия, которой нет в этой раздаче, — ищется через карточку.
    @State private var nextRoute: Route?
    /// С какого момента загрузка стоит на месте.
    @State private var stuckSince: Date?
    @State private var now = Date()

    private enum Stage: Equatable {
        case connecting
        case fetchingInfo
        case buffering
        case ready
        case failed(String)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            CinematicBackdrop(url: model.images.url(
                session.item?.backdropPath ?? session.item?.posterPath, .backdropLarge
            ))

            VStack(alignment: .leading, spacing: 18) {
                Spacer()
                titleBlock
                ProgressBeam(progress: beamProgress, isIndeterminate: isIndeterminate, failed: isFailed)
                    .frame(height: 3)
                statusBlock
                actions
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 36)
        }
        // Плашка — снизу, над кнопкой: наверху она пряталась под островком.
        .overlay(alignment: .bottom) {
            if let downloadMessage {
                Label(downloadMessage, systemImage: "arrow.down.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: .capsule)
                    .overlay { Capsule().strokeBorder(Palette.accent.opacity(0.4)) }
                    .environment(\.colorScheme, .dark)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 120)
                    .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.9)))
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(.black)
        .preferredColorScheme(.dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        // Панель вкладок спрятана, чтобы кадр был во весь экран; выезжает
        // на мгновение, когда в неё летит загрузка.
        .toolbar(showsTabBar ? .visible : .hidden, for: .tabBar)
        .animation(Motion.spring, value: showsTabBar)
        .toolbar { episodeMenu }
        .toolbar { downloadButton }
        .task(id: attempt) { await start() }
        .task(id: file?.id) { await buffer() }
        .onChange(of: stage) { autoStartIfReady() }
        .onDisappear(perform: release)
        .sensoryFeedback(.success, trigger: stage == .ready)
        .fullScreenCover(item: $playing) { request in
            PlayerScreen(request: request)
        }
        .navigationDestination(item: $nextRoute) { route in
            RouteView(route: route)
        }
    }

    // MARK: - Текст

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !details.isEmpty {
                Text(details.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.6)
                    .foregroundStyle(Palette.accent)
                    .lineLimit(1)
            }
            Text(session.item?.title ?? candidate.title)
                .font(.system(size: 40, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.5), radius: 16, y: 4)
        }
        .appear()
    }

    /// Серия, перевод, качество — одной строкой над названием.
    private var details: String {
        [
            target.map { "S\($0.season) · E\($0.episode)" },
            voice,
            navigationTitle == candidate.title ? nil : navigationTitle,
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: "  ·  ")
    }

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(statusTitle)
                    .font(.headline)
                    .foregroundStyle(isFailed ? Palette.warn : .white)
                    .id(statusTitle)
                    .transition(.opacity.combined(with: .offset(y: 6)))
                Spacer()
                if stage == .buffering, let torrent, torrent.preloadSize > 0 {
                    Text("\(Int((torrent.preloadProgress * 100).rounded()))%")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(Palette.accent)
                        .contentTransition(.numericText())
                }
            }
            .animation(.easeOut(duration: 0.3), value: statusTitle)

            Text(statusDetail)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isStuck ? Palette.warn.opacity(0.9) : .white.opacity(0.55))
                .lineLimit(3, reservesSpace: false)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if isFailed {
            Button {
                attempt += 1
            } label: {
                Label("Попробовать ещё раз", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.white.opacity(0.12), in: .capsule)
            }
            .buttonStyle(.pressable)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        } else if file != nil {
            // Запуск сам по готовности буфера; кнопка — для нетерпеливых
            // и для возврата из плеера.
            Button {
                playing = playbackRequest()
            } label: {
                if stage == .ready {
                    AccentButtonLabel(title: "Смотреть")
                } else {
                    Label("Смотреть сейчас", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.white.opacity(0.1), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }
                }
            }
            .buttonStyle(.pressable(scale: 0.97))
            .transition(.opacity)
        }
    }

    /// Серия пака — только когда её выбирает зритель, а не карточка.
    @ToolbarContentBuilder
    private var episodeMenu: some ToolbarContent {
        if session.target == nil, let layout, layout.episodes.count > 1 {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(layout.episodes.prefix(80)) { entry in
                        Button {
                            autoStarted = false
                            file = entry.video
                        } label: {
                            if entry.video.id == file?.id {
                                Label(entry.label, systemImage: "checkmark")
                            } else {
                                Text(entry.label)
                            }
                        }
                    }
                } label: {
                    Label(
                        layout.episodes.first { $0.video.id == file?.id }?.label ?? "Серия",
                        systemImage: "list.bullet"
                    )
                    .labelStyle(.titleAndIcon)
                }
            }
        }
    }

    // MARK: - Загрузка

    @State private var downloadMessage: String?
    @State private var showsTabBar = false
    @State private var downloadButtonFrame: CGRect = .zero
    @Environment(\.isInSheet) private var isInSheet

    private var downloaded: DownloadRecord? {
        guard let file else { return nil }
        return model.downloads.record(infoHash: candidate.infoHash, fileID: file.id)
    }

    @ToolbarContentBuilder
    private var downloadButton: some ToolbarContent {
        if let file {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    download(file)
                } label: {
                    Image(systemName: downloadIcon)
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            downloadButtonFrame = $0
                        }
                }
                .disabled(!canDownload)
            }
        }
    }

    /// Качать можно новое или то, что сорвалось.
    private var canDownload: Bool {
        guard let downloaded else { return true }
        if case .failed = downloaded.status { return true }
        return false
    }

    private var downloadIcon: String {
        guard let downloaded else { return "arrow.down.circle" }
        switch downloaded.status {
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.arrow.circlepath"
        default: return "arrow.down.circle.dotted"
        }
    }

    private func download(_ file: TorrentFile) {
        let entry = layout?.episodes.first { $0.video.id == file.id }
        do {
            try model.downloads.enqueue(
                session: session, file: file, details: details,
                season: target?.season ?? entry?.season,
                episode: target?.episode ?? entry?.episode
            )
            celebrate()
        } catch let error as DownloadManager.EnqueueError {
            flash(error.message)
        } catch {
            flash(error.localizedDescription)
        }
    }

    /// В листе панели вкладок нет — там простая плашка. Иначе панель
    /// выезжает, иконка летит в неё и панель снова уходит.
    private func celebrate() {
        guard !isInSheet else {
            flash("Добавлено в загрузки")
            return
        }
        let frame = downloadButtonFrame == .zero
            ? CGRect(x: UIScreen.main.bounds.width - 64, y: 70, width: 44, height: 44)
            : downloadButtonFrame
        showsTabBar = true
        Task {
            // Иконка стартует, когда панель уже почти выехала: цель видна.
            try? await Task.sleep(for: .milliseconds(220))
            model.launchFlight(from: frame)
            // Полёт, волна и полторы секунды, чтобы увидеть новую вкладку.
            try? await Task.sleep(for: .seconds(0.95 + 1.5))
            showsTabBar = false
        }
    }

    private func flash(_ message: String) {
        withAnimation(Motion.spring) { downloadMessage = message }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(Motion.spring) { downloadMessage = nil }
        }
    }

    // MARK: - Состояние

    private var isFailed: Bool {
        if case .failed = stage { return true }
        return false
    }

    private var isIndeterminate: Bool {
        stage == .connecting || stage == .fetchingInfo
            || (stage == .buffering && (torrent?.preloadSize ?? 0) == 0)
    }

    private var beamProgress: Double {
        switch stage {
        case .ready: 1
        case .buffering: torrent?.preloadProgress ?? 0
        default: 0
        }
    }

    /// Долго ничего не происходит — пора объяснить почему.
    private var isStuck: Bool {
        guard let stuckSince else { return false }
        return now.timeIntervalSince(stuckSince) > 20
    }

    private var statusTitle: String {
        switch stage {
        case .connecting: "Запускаем движок"
        case .fetchingInfo: "Ищем раздачу"
        case .buffering: "Загружаем начало"
        case .ready: "Приятного просмотра"
        case .failed: "Не получилось"
        }
    }

    private var statusDetail: String {
        if case .failed(let message) = stage { return message }
        if isStuck {
            return stage == .fetchingInfo
                ? "Раздача не отвечает. Если включён VPN, он может блокировать торренты — выключите его или попробуйте другую раздачу."
                : "Загрузка стоит. Возможно, у раздачи не осталось сидов или VPN режет торренты."
        }
        let peers = torrent?.activePeers ?? 0
        let found = torrent?.totalPeers ?? 0
        switch stage {
        case .connecting:
            return "Пара секунд"
        case .fetchingInfo:
            return found > 0 ? "\(Plural.peers(found)) · получаем список файлов" : "Опрашиваем трекеры"
        case .buffering, .ready:
            let speed = (torrent?.downloadSpeed ?? 0) / 1_048_576
            return String(format: "%.1f МБ/с", speed) + " · " + Plural.peers(peers)
        case .failed:
            return ""
        }
    }

    /// Для магнита, открытого извне, разобрать качество обычно нечем —
    /// тогда подпись пустая.
    private var navigationTitle: String {
        let label = candidate.parsed.shortLabel
        return label.isEmpty ? candidate.title : label
    }

    /// Буфер набран — фильм стартует сам, один раз.
    private func autoStartIfReady() {
        guard stage == .ready, !autoStarted, playing == nil else { return }
        autoStarted = true
        Task {
            // Мгновение на галочку и отклик — иначе экран мелькает.
            try? await Task.sleep(for: .milliseconds(450))
            guard stage == .ready, playing == nil else { return }
            playing = playbackRequest()
        }
    }

    // MARK: - Плеер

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
        let next = nextUp(after: entry, season: season, episode: episode)
        let session = self.session
        let model = self.model
        return PlaybackRequest(
            url: stream(file),
            title: entry.map { "\(title) · \($0.label)" } ?? title,
            externalAudio: audio,
            subtitles: subtitles,
            voice: voice,
            resumeAt: resume,
            next: next,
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

    /// Следующая серия. Сначала — в этой же раздаче: пак сезона качается
    /// одним торрентом, и переход мгновенный. Иначе у сериала из каталога
    /// карточка найдёт следующую серию сама, с тем же переводом.
    private func nextUp(after entry: EpisodeEntry?, season: Int?, episode: Int?) -> NextUp? {
        if let layout, let entry,
           let index = layout.episodes.firstIndex(where: { $0.video.id == entry.video.id }),
           index + 1 < layout.episodes.count {
            let next = layout.episodes[index + 1]
            let nextSeason = next.season ?? season
            return NextUp(label: nextSeason.map { "Сезон \($0), серия \(next.episode)" } ?? "Серия \(next.episode)") {
                current = nextSeason.map { EpisodeTarget(season: $0, episode: next.episode) }
                autoStarted = false
                file = next.video
            }
        }
        if let item = session.item, item.kind == .tv, let season, let episode {
            return NextUp(label: nil) {
                nextRoute = .title(item, autoplay: EpisodeTarget(season: season, episode: episode))
            }
        }
        return nil
    }

    // MARK: - Работа с движком

    private func start() async {
        do {
            stage = .connecting
            stuckSince = nil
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
                track(current)
                if current.status.isReady, !current.files.isEmpty { break }
                try await Task.sleep(for: .milliseconds(500))
            }
            guard let ready = torrent, !ready.files.isEmpty else {
                stage = .failed("За две минуты раздача так и не ответила. Попробуйте другую — или выключите VPN, если он включён.")
                return
            }

            let layout = EpisodeMatcher().match(files: ready.files)
            self.layout = layout
            // С анимацией: вместе с файлом в панели появляется кнопка
            // загрузки, и она должна выплыть, а не выскочить.
            withAnimation(Motion.spring) {
                file = episodeFile(in: layout)
                    ?? layout.episodes.first?.video
                    ?? ready.playableFiles.max { $0.length < $1.length }
            }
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

    /// Отмечает, с какого момента загрузка стоит: пока нет списка файлов,
    /// стоит всё ожидание — подключения к пирам без метаданных ничего не
    /// дают; потом — время без единого килобайта в секунду.
    private func track(_ current: EngineTorrent) {
        now = Date()
        let idle = current.files.isEmpty || current.downloadSpeed < 1024
        if !idle {
            stuckSince = nil
        } else if stuckSince == nil {
            stuckSince = now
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

        let started = Date()
        while !Task.isCancelled {
            guard let current = try? await client.torrent(hash: hash) else { break }
            torrent = current
            track(current)
            if Self.enoughToStart(current, waited: Date().timeIntervalSince(started)) {
                stage = .ready
                break
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Хватит ли набранного, чтобы начать. Последние проценты буфера
    /// часто тянутся дольше первых: хвост приходит от медленных пиров.
    /// Дальше VLC держит свой запас, а движок докачивает впереди.
    static func enoughToStart(_ torrent: EngineTorrent, waited: TimeInterval) -> Bool {
        guard torrent.preloadSize > 0 else { return false }
        if torrent.preloadProgress >= 0.85 { return true }
        return waited > 12 && torrent.preloadedBytes >= 4 << 20
    }

    /// Выгружает раздачу из памяти, чтобы не греть устройство впустую.
    private func release() {
        guard let client, let hash = torrent?.hash else { return }
        // Раздачу качают в загрузки — выгрузка оборвала бы их.
        guard !model.downloads.isBusy(hash: hash) else { return }
        Task { try? await client.drop(hash: hash) }
    }
}


/// Склонение русских числительных.
enum Plural {
    static func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = n % 100, units = n % 10
        if (11...14).contains(tens) { return many }
        switch units {
        case 1: return one
        case 2...4: return few
        default: return many
        }
    }

    static func peers(_ n: Int) -> String { "\(n) " + form(n, "пир", "пира", "пиров") }
}
