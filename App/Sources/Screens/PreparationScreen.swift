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

    /// Раздача, победившая в гонке, — до её окончания основная.
    private var candidate: TorrentCandidate { chosen ?? session.candidate }
    private var target: EpisodeTarget? { session.target }
    private var voice: String? { session.voice }

    @Environment(AppModel.self) private var model
    @State private var stage = Stage.connecting
    @State private var torrent: EngineTorrent?
    @State private var layout: MediaLayout?
    @State private var file: TorrentFile?
    @State private var client: TorrServerClient?
    @State private var chosen: TorrentCandidate?
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    /// Фильм уже запускался сам — после возврата из плеера повторно не стартуем.
    @State private var autoStarted = false
    /// Серию выбрали вручную — не ту, что просили из карточки.
    @State private var manualPick = false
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
        } else if file != nil, stage != .ready {
            // Запуск сам по готовности буфера; кнопка — для нетерпеливых.
            // Когда буфер набран, фильм уже стартует, и её нет.
            Button {
                startPlayback()
            } label: {
                Label("Смотреть сейчас", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.white.opacity(0.1), in: .capsule)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }
            }
            .buttonStyle(.pressable(scale: 0.97))
            .transition(.opacity)
        }
    }

    /// Серия пака — только когда её выбирает зритель, а не карточка.
    @ToolbarContentBuilder
    private var episodeMenu: some ToolbarContent {
        // Выбор серии — когда раздача пак без цели, или когда нужная серия
        // не нашлась и выбирать приходится вручную.
        if let layout, layout.episodes.count > 1, session.target == nil || manualPick || file == nil {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(layout.episodes.prefix(80)) { entry in
                        Button {
                            autoStarted = false
                            manualPick = true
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
                session: liveSession, file: file, details: details,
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
        guard stage == .ready, !autoStarted else { return }
        autoStarted = true
        Task {
            // Мгновение на отклик — иначе экран мелькает.
            try? await Task.sleep(for: .milliseconds(350))
            guard stage == .ready else { return }
            startPlayback()
        }
    }

    // MARK: - Плеер

    /// Сессия с раздачей, победившей в гонке.
    private var liveSession: WatchSession {
        WatchSession(
            item: session.item, candidate: candidate, target: session.target, voice: session.voice,
            alternates: session.alternates.filter { $0.infoHash != candidate.infoHash }
                + (candidate.infoHash != session.candidate.infoHash ? [session.candidate] : []),
            reserves: session.reserves
        )
    }

    private func playbackRequest() -> PlaybackRequest? {
        guard let file, let client, let torrent else { return nil }
        return PlaybackBuilder.request(
            .init(session: liveSession, client: client, torrent: torrent, layout: layout),
            // Выбранная вручную серия записывается под своим номером.
            file: file, target: manualPick ? nil : target, model: model
        )
    }

    /// Отдаёт фильм общему плееру и уходит: свернёшь плеер — под ним
    /// карточка фильма, а не экран раздачи.
    private func startPlayback() {
        guard let request = playbackRequest() else { return }
        // Сериал закрепляется за раздачей, которая реально пошла, — с
        // учётом гонки: следующие серии возьмутся из неё же, если она их
        // покрывает.
        if session.item?.kind == .tv {
            model.memory.pin(candidate, for: session.titleKey)
        }
        model.player.play(request)
        if isInSheet {
            model.openedMagnet = nil
        } else {
            dismiss()
        }
    }

    // MARK: - Работа с движком

    private func start() async {
        do {
            stage = .connecting
            stuckSince = nil
            let client = try await model.engineClient()
            self.client = client

            stage = .fetchingInfo
            chosen = nil
            let ready = try await race(client)
            guard let ready, !ready.files.isEmpty else {
                stage = .failed("За две минуты раздача так и не ответила. Попробуйте другую — или выключите VPN, если он включён.")
                return
            }

            let layout = EpisodeMatcher().match(files: ready.files)
            self.layout = layout
            // С анимацией: вместе с файлом в панели появляется кнопка
            // загрузки, и она должна выплыть, а не выскочить.
            if let target {
                // Нужна конкретная серия. Не нашлась — говорим прямо и даём
                // выбрать самому: раньше молча включалась первая серия
                // первого сезона.
                let found = EpisodeMatcher().file(
                    season: target.season, episode: target.episode, in: layout, files: ready.files
                )
                withAnimation(Motion.spring) { file = found }
                if found == nil {
                    stage = .failed(layout.episodes.isEmpty
                        ? "В этой раздаче не нашлась \(target.episode)-я серия \(target.season)-го сезона. Попробуйте другую раздачу."
                        : "В этой раздаче не нашлась \(target.episode)-я серия \(target.season)-го сезона. Выберите серию сами — кнопка вверху справа — или вернитесь к другой раздаче.")
                }
            } else {
                withAnimation(Motion.spring) {
                    file = layout.episodes.first?.video
                        ?? ready.playableFiles.max { $0.length < $1.length }
                }
                if file == nil {
                    stage = .failed("В раздаче нет видеофайлов.")
                }
            }
        } catch is CancellationError {
            return
        } catch let error as TorrServerClient.ClientError {
            stage = .failed(error.message)
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    /// Гонка раздач: основная и до двух запасных того же перевода и
    /// качества открываются разом, побеждает та, что первой отдала список
    /// файлов с живыми пирами. Проигравшие сразу выгружаются.
    private func race(_ client: TorrServerClient) async throws -> EngineTorrent? {
        let first = session.candidate
        var contenders: [(candidate: TorrentCandidate, hash: String)] = []
        let added = try await client.add(link: first.magnet, title: first.title)
        contenders.append((first, added.hash))
        torrent = added
        for spare in session.alternates.prefix(2) where spare.infoHash != first.infoHash {
            if let extra = try? await client.add(link: spare.magnet, title: spare.title) {
                contenders.append((spare, extra.hash))
            }
        }

        let started = Date()
        let deadline = started.addingTimeInterval(120)
        while !Task.isCancelled, Date() < deadline {
            var states: [EngineTorrent] = []
            for contender in contenders {
                if let state = try? await client.torrent(hash: contender.hash) { states.append(state) }
            }
            guard states.count == contenders.count else {
                try await Task.sleep(for: .milliseconds(500))
                continue
            }
            // На экране — самая живая из раздач, чтобы цифры не стояли на нуле.
            let liveliest = states.max { $0.activePeers < $1.activePeers } ?? states[0]
            torrent = liveliest
            track(liveliest)

            let probes = states.enumerated().map { index, state in
                CandidateRace.Probe(
                    index: index, hasFiles: !state.files.isEmpty,
                    activePeers: state.activePeers, seeders: state.connectedSeeders,
                    speed: state.downloadSpeed
                )
            }
            if let winner = CandidateRace.winner(probes, waited: Date().timeIntervalSince(started)) {
                for (index, contender) in contenders.enumerated() where index != winner {
                    if !model.downloads.isBusy(hash: contender.hash), !model.player.isPlaying(hash: contender.hash) {
                        try? await client.drop(hash: contender.hash)
                    }
                }
                if winner != 0 { chosen = contenders[winner].candidate }
                torrent = states[winner]
                return states[winner]
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        return nil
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
        // Фильм смотрят в общем плеере — раздача нужна ему.
        guard !model.player.isPlaying(hash: hash) else { return }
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
