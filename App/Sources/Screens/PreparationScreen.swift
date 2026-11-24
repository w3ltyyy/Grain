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
    /// Уже переподключались сами — второй раз не стоит, дальше решает зритель.
    @State private var autoReconnected = false
    /// Подпись, которую новая попытка покажет вместо пустой.
    @State private var nextNote: String?
    @State private var now = Date()
    /// Открытые раздачи: до старта — участники гонки, после — запасные,
    /// на которые можно перейти, если выбранная поползёт.
    @State private var race: SourceRace?
    /// Раздача, из которой набирается буфер.
    @State private var activeHash: String?
    /// Сколько раз уже переходили на другую раздачу — не больше двух,
    /// чтобы не метаться.
    @State private var switches = 0
    /// Раздачи, которые уже открывались, — чтобы подкрепление не повторялось.
    @State private var tried: Set<InfoHash> = []
    /// Сколько раз докладывали в гонку новые раздачи из-за медленной.
    @State private var escalations = 0
    /// Что приложение решило за зрителя: другое качество, другая раздача.
    @State private var sourceNote: String?
    /// Показанный прогресс — только растёт: переход на другую раздачу или
    /// серию не откатывает полосу назад. Сбрасывается новой попыткой.
    @State private var shownProgress: Double = 0
    /// Показанный шаг — тоже только вперёд: пиры то находятся, то
    /// пропадают, и шаги не должны мигать назад.
    @State private var shownStep = StartStep.source
    /// Основной цвет кадра — для «Смотреть сейчас».
    @State private var filmColor: Color?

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

            // Название, счётчик старта и кнопки. Цифры для любопытных —
            // строкой под шагами, без мелкого серого текста.
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                titleBlock
                StartMeter(
                    title: statusTitle,
                    progress: isIndeterminate && shownProgress < 0.05 ? nil : shownProgress,
                    step: shownStep,
                    failed: isFailed,
                    finished: stage == .ready
                )
                .padding(.top, GPlatform.isMac ? 36 : 28)
                detailBlock
                    .padding(.top, 14)
                actions
                    .padding(.top, 24)
            }
            .frame(maxWidth: GPlatform.isMac ? 640 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.smooth(duration: 0.45), value: stage)
            .padding(.horizontal, GPlatform.isMac ? 56 : 24)
            .padding(.bottom, GPlatform.isMac ? 56 : 30)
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
        .inlineNavigationTitle()
        .clearNavigationBar()
        // Панель вкладок спрятана, чтобы кадр был во весь экран; выезжает
        // на мгновение, когда в неё летит загрузка.
        .tabBarVisible(showsTabBar)
        .animation(Motion.spring, value: showsTabBar)
        .toolbar { episodeMenu }
        .toolbar { downloadButton }
        .task(id: attempt) {
            shownProgress = 0
            shownStep = .source
            await start()
        }
        .onChange(of: overallProgress) { _, now in
            if now > shownProgress { shownProgress = now }
        }
        .onChange(of: currentStep) { _, now in
            if now.rawValue > shownStep.rawValue { withAnimation(GMotion.grow) { shownStep = now } }
        }
        .task(id: session.item?.id) {
            let url = model.images.url(session.item?.backdropPath, .backdropLarge)
            if let color = await FilmColor.of(url) { filmColor = color }
        }
        #if os(macOS)
        // Кадр во всё окно: нижняя панель разделов здесь только мешает.
        .onAppear { model.hidesDock = true }
        .onDisappear { model.hidesDock = false }
        #endif
        .task(id: bufferKey) { await buffer() }
        .onChange(of: stage) { _, now in
            if case .failed(let reason) = now {
                GrainLog.playback.error("Подготовка «\(session.item?.title ?? candidate.title, privacy: .public)»: \(reason, privacy: .public)")
            }
            autoStartIfReady()
        }
        .onDisappear(perform: release)
        .sensoryFeedback(.success, trigger: stage == .ready)

    }

    // MARK: - Текст

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !metaLine.isEmpty {
                Text(metaLine)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Text(session.item?.title ?? candidate.title)
                .font(.system(size: GPlatform.isMac ? 56 : 40, weight: .bold))
                .tracking(GPlatform.isMac ? -1.4 : -1)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 6)
        }
        .appear()
    }

    /// «Сезон 1 · Серия 2 — Официальный дубляж · Full HD» одной тихой строкой.
    private var metaLine: String {
        var parts: [String] = []
        if let target { parts.append("Сезон \(target.season) · Серия \(target.episode)") }
        if let voice, !voice.isEmpty { parts.append(voice) }
        if !qualityLabel.isEmpty { parts.append(qualityLabel) }
        return parts.joined(separator: " · ")
    }

    /// Скорость и пиры — когда раздача уже выбрана: во время гонки цифры
    /// скачут между разными раздачами и только путают.
    private var statsLine: String? {
        guard let torrent, stage == .buffering || stage == .ready else { return nil }
        var parts = [SpeedLabel.text(torrent.downloadSpeed), Plural.peers(torrent.activePeers)]
        parts.append(contentsOf: [candidate.tracker.label, candidate.sizeLabel].compactMap { $0 })
        return parts.joined(separator: "  ·  ")
    }

    /// «Full HD · BDRip» — без названия раздачи, оно длинное.
    private var qualityLabel: String {
        let tier = QualityTier(candidate.parsed.resolution)
        return tier == .unknown ? (candidate.parsed.source?.label ?? "") : tier.label
    }

    /// Путь до старта: набранное к тому, сколько нужно по битрейту.
    private var startProgress: Double {
        guard let torrent, torrent.preloadSize > 0, let file else { return 0 }
        let bitrate = BufferPolicy.bitrate(fileBytes: file.length, runtimeMinutes: session.runtime, isEpisode: target != nil)
        let goal = BufferPolicy.target(preloadSize: torrent.preloadSize, speed: torrent.downloadSpeed, bitrate: bitrate)
        return min(1, Double(torrent.preloadedBytes) / Double(max(goal, 1)))
    }

    /// Серия, перевод, качество — для записи в загрузки.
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

    /// Что значат цифры — одной строкой; сами цифры и решения приложения —
    /// ниже, чуть тише.
    private var detailBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(statusDetail)
                .font(.system(size: 15))
                .foregroundStyle(isStuck || isFailed ? Palette.warn : .white.opacity(0.78))
                .lineLimit(3, reservesSpace: false)
                .fixedSize(horizontal: false, vertical: true)
                .id(statusDetail)
                .transition(.opacity)
            if let statsLine {
                Text(statsLine)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .transition(.opacity)
            }
            if let sourceNote {
                Label(sourceNote, systemImage: "arrow.triangle.swap")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(.white.opacity(0.14), in: .capsule)
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
            }
        }
        .animation(.smooth, value: sourceNote)
        .animation(.smooth, value: statsLine == nil)
        .animation(.smooth, value: statusDetail)
    }

    /// Текущий шаг для счётчика.
    private var currentStep: StartStep {
        switch stage {
        case .connecting: .source
        case .fetchingInfo: (torrent?.totalPeers ?? 0) > 0 ? .files : .source
        case .buffering, .ready: .buffer
        case .failed: file != nil ? .buffer : (torrent?.totalPeers ?? 0) > 0 ? .files : .source
        }
    }

    /// Общий путь до старта: шаги до буфера — первые 20 %, буфер — остальное.
    private var overallProgress: Double {
        switch stage {
        case .connecting: 0.03
        case .fetchingInfo: (torrent?.totalPeers ?? 0) > 0 ? 0.12 : 0.06
        case .buffering: 0.2 + 0.8 * startProgress
        case .ready: 1
        case .failed: shownProgress
        }
    }

    @ViewBuilder
    private var actions: some View {
        if isFailed {
            HStack(spacing: 10) {
                Button {
                    attempt += 1
                } label: {
                    Label("Попробовать ещё раз", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PrepButtonStyle(prominent: true))
                Button { dismiss() } label: {
                    Label("Другой перевод", systemImage: "list.bullet")
                }
                .buttonStyle(PrepButtonStyle())
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        } else if stage != .ready, file != nil || isStuck {
            // Кнопки переносятся на вторую строку, если не влезают в одну.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actionButtons }
                VStack(alignment: .leading, spacing: 10) { actionButtons }
            }
            .animation(Motion.spring, value: isStuck)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if file != nil { watchNowButton }
        if isStuck {
            // Запасная раздача уже открыта — переход в одно нажатие.
            if hasRunnerUp {
                stuckButton("Другая раздача", symbol: "arrow.triangle.swap") {
                    Task { await switchToRunnerUp(manual: true) }
                }
            } else {
                // Переоткрыть раздачи: движок заново спросит трекеры и
                // соберёт пиров — замолчавшая раздача часто оживает.
                stuckButton("Переподключиться", symbol: "arrow.clockwise") { attempt += 1 }
            }
            stuckButton("Другой перевод", symbol: "list.bullet") { dismiss() }
        }
    }

    private func stuckButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(PrepButtonStyle())
        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
    }

    private var watchNowButton: some View {
        Group {
            // Запуск сам по готовности буфера; кнопка — для нетерпеливых.
            // Когда буфер набран, фильм уже стартует, и её нет.
            Button {
                startPlayback()
            } label: {
                Label("Смотреть сейчас", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(FilmButtonStyle(tint: filmColor, height: 44))
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        }
    }

    /// Серия пака — только когда её выбирает зритель, а не карточка.
    @ToolbarContentBuilder
    private var episodeMenu: some ToolbarContent {
        // Выбор серии — когда раздача пак без цели, или когда нужная серия
        // не нашлась и выбирать приходится вручную.
        if let layout, layout.episodes.count > 1, session.target == nil || manualPick || file == nil {
            ToolbarItem(placement: .primaryAction) {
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
            ToolbarItem(placement: .primaryAction) {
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
            ? CGRect(x: Self.screenWidth - 64, y: 70, width: 44, height: 44)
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
        case .buffering: startProgress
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
        case .fetchingInfo: shownStep == .files ? "Получаем список файлов" : "Подключаемся к раздаче"
        case .buffering: "Загружаем начало"
        case .ready: "Начинаем"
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
            return found > 0 ? "Нашли \(Plural.peers(found)) — спрашиваем, что в раздаче" : "Опрашиваем трекеры"
        case .buffering:
            // Цифры — в карточке ниже; здесь — что они значат.
            guard let file, let speed = torrent?.downloadSpeed, speed > 0 else { return "Подключаемся к пирам" }
            let bitrate = BufferPolicy.bitrate(fileBytes: file.length, runtimeMinutes: session.runtime, isEpisode: target != nil) ?? 0
            if bitrate > 0, speed >= bitrate * 1.5 { return "Скорость с запасом — начнём через пару секунд" }
            if bitrate > 0, speed >= bitrate { return "Скорость хватает — набираем небольшой запас" }
            return "Раздача медленнее фильма — набираем запас побольше, чтобы не было пауз"
        case .ready:
            return Plural.peers(peers)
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
            reserves: session.reserves,
            runtime: session.runtime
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
        // Запасные больше не нужны: у плеера своё спасение застрявшей
        // раздачи, а лишние соединения отнимают скорость у той, что играет.
        race?.drop()
        model.player.play(request)
        if isInSheet {
            model.openedMagnet = nil
        } else {
            dismiss()
        }
    }

    // MARK: - Работа с движком

    /// Буфер перезапускается при смене файла или раздачи: у двух раздач
    /// номер файла может совпасть.
    private var bufferKey: String {
        "\(activeHash ?? "")#\(file?.id ?? -1)"
    }

    /// Запасная раздача открыта и в ней есть нужный файл.
    private var hasRunnerUp: Bool {
        race?.runners.contains { $0.file != nil } ?? false
    }

    private func start() async {
        // Новая попытка — прошлые раздачи больше не нужны.
        await race?.dropAll()
        race = nil
        if let client, let old = activeHash,
           !model.downloads.isBusy(hash: old), !model.player.isPlaying(hash: old) {
            // Дожидаемся: та же раздача сейчас добавится заново, и
            // запоздавшая выгрузка выбила бы её.
            try? await client.drop(hash: old)
        }
        do {
            stage = .connecting
            stuckSince = nil
            sourceNote = nextNote
            nextNote = nil
            switches = 0
            let client = try await model.engineClient()
            self.client = client

            stage = .fetchingInfo
            chosen = nil
            activeHash = nil
            layout = nil
            file = nil

            let race = SourceRace(client: client, target: target) { [model] hash in
                model.downloads.isBusy(hash: hash) || model.player.isPlaying(hash: hash)
            }
            self.race = race
            let lineup = SourceRace.lineup(for: session)
            tried = Set(lineup.map(\.candidate.infoHash))
            escalations = 0
            await race.open(lineup)
            if Task.isCancelled { race.drop(); return }
            guard !race.runners.isEmpty else {
                stage = .failed("Движок не принял раздачу. Попробуйте ещё раз или выберите другую.")
                return
            }
            torrent = race.runners.first?.state

            // Запасных нет — «Продолжить», виджет, ссылка. Ищем их сразу,
            // параллельно, а в гонку они войдут, если основная промолчит.
            let reinforcements: Task<[RaceLineup.Entry], Never>? =
                session.spares.isEmpty && session.item != nil
                ? Task { [model, session] in await model.freshSpares(for: session) }
                : nil

            let outcome = try await race.run(timeout: 75, reinforcements: reinforcements) { race, _ in
                if let live = race.liveliest?.state {
                    torrent = live
                    track(live)
                }
            }
            switch outcome {
            case .won(let runner):
                adopt(runner, from: race)
            case .missingEpisode(let runner):
                // Серии нет ни в одной раздаче — говорим прямо и даём
                // выбрать самому из первой: раньше молча включалась первая
                // серия первого сезона.
                race.detach(runner.hash)
                race.drop()
                chosen = runner.candidate.infoHash == session.candidate.infoHash ? nil : runner.candidate
                activeHash = runner.hash
                torrent = runner.state
                layout = runner.layout
                let what = target.map { "\($0.episode)-я серия \($0.season)-го сезона" } ?? "видео"
                stage = .failed((runner.layout?.episodes.isEmpty ?? true)
                    ? "В раздачах не нашлась \(what). Попробуйте другой перевод или качество."
                    : "В раздачах не нашлась \(what). Выберите серию сами — кнопка вверху справа — или вернитесь к другой раздаче.")
            case .timedOut:
                race.drop()
                stage = .failed("Больше минуты ни одна раздача не ответила. Попробуйте другой перевод или качество — или выключите VPN, если он включён.")
            }
        } catch is CancellationError {
            race?.drop()
            return
        } catch let error as TorrServerClient.ClientError {
            stage = .failed(error.message)
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    /// Победитель становится основной раздачей. Две запасные с нужным
    /// файлом остаются открытыми: если основная поползёт на буфере,
    /// переход будет мгновенным. Остальные выгружаются.
    private func adopt(_ runner: SourceRace.Runner, from race: SourceRace) {
        let previous = candidate
        race.detach(runner.hash)
        let keep = race.runners.filter { $0.file != nil }.prefix(2).map(\.hash)
        race.drop(keeping: Set(keep))

        chosen = runner.candidate.infoHash == session.candidate.infoHash ? nil : runner.candidate
        if runner.candidate.infoHash != previous.infoHash {
            sourceNote = runner.isFallback
                ? "\(Self.quality(previous)) не отвечает — включаем \(Self.quality(runner.candidate))"
                : "Взяли более живую раздачу с тем же переводом"
        }
        layout = runner.layout
        torrent = runner.state
        activeHash = runner.hash
        stuckSince = nil
        // С анимацией: вместе с файлом в панели появляется кнопка
        // загрузки, и она должна выплыть, а не выскочить.
        withAnimation(Motion.spring) { file = runner.file }
    }

    private static func quality(_ candidate: TorrentCandidate) -> String {
        let label = QualityTier(candidate.parsed.resolution).label
        return label == QualityTier.unknown.label ? "Выбранное качество" : label
    }

    /// Переход на запасную раздачу, пока набирается буфер.
    ///
    /// - Parameter manual: зритель нажал сам — тогда берём лучшую из
    ///   запасных без проверки перевеса.
    private func switchToRunnerUp(manual: Bool) async {
        guard let race, let current = torrent, let old = activeHash else { return }
        await race.refresh()
        let me = CandidateRace.Probe(
            index: -1, hasFiles: true, activePeers: current.activePeers,
            seeders: current.connectedSeeders, speed: current.downloadSpeed
        )
        let probes = race.probes
        let pick: Int? = manual
            ? probes.filter(\.hasFiles).max { CandidateRace.score($0) < CandidateRace.score($1) }?.index
            : probes.first { CandidateRace.shouldSwitch(from: me, to: $0) }?.index
        guard let pick else { return }
        let runner = race.runners[pick]
        switches += 1
        adopt(runner, from: race)
        sourceNote = manual ? "Переключились на другую раздачу" : "Раздача медленная — перешли на более живую"
        // Медленная выгружается: открытая, она отнимала бы соединения у
        // новой, а вернуться к ней всё равно незачем.
        if !model.downloads.isBusy(hash: old), !model.player.isPlaying(hash: old) {
            try? await race.client.drop(hash: old)
        }
    }

    /// Докладывает в гонку непроверенные раздачи того же перевода: сначала
    /// того же качества, потом соседнего. Не больше двух раз за попытку —
    /// каждая открытая раздача отнимает соединения у основной.
    private func reinforce() async {
        guard let race, escalations < 2 else { return }
        let wanted = QualityTier(session.candidate.parsed.resolution)
        let fresh = session.spares.filter { !tried.contains($0.infoHash) && RaceLineup.fits($0, like: session.candidate) }
        guard !fresh.isEmpty else { return }
        let next = fresh.prefix(3).map {
            RaceLineup.Entry(candidate: $0, isFallback: QualityTier($0.parsed.resolution) != wanted)
        }
        escalations += 1
        tried.formUnion(next.map(\.candidate.infoHash))
        await race.open(next)
    }

    /// Отмечает, с какого момента загрузка стоит: пока нет списка файлов,
    /// стоит всё ожидание — подключения к пирам без метаданных ничего не
    /// дают; потом — время без единого килобайта в секунду.
    private func track(_ current: EngineTorrent) {
        now = Date()
        // График скорости: последние полминуты.
        let idle = current.files.isEmpty || current.downloadSpeed < 1024
        if !idle {
            stuckSince = nil
        } else if stuckSince == nil {
            stuckSince = now
        }
    }

    /// Предзагрузка выбранного файла. Перезапускается при смене серии или
    /// раздачи.
    ///
    /// Сколько набирать, решает битрейт: быстрой раздаче хватает пары
    /// секунд фильма, медленной нужно больше — иначе пауза через минуту.
    /// Если раздача заметно медленнее фильма, а запасная живее, переходим
    /// на неё сами.
    private func buffer() async {
        guard let file, let client, let hash = activeHash, !isFailed || manualPick else { return }
        stage = .buffering

        // Движок держит запрос предзагрузки открытым до её конца,
        // поэтому он идёт отдельной задачей, а прогресс опрашивается.
        let preload = Task {
            try? await client.preload(hash: hash, fileID: file.id, name: file.name)
        }
        defer { preload.cancel() }

        let isEpisode = target != nil || layout?.episodes.contains { $0.video.id == file.id && $0.episode > 0 } == true
        let bitrate = BufferPolicy.bitrate(fileBytes: file.length, runtimeMinutes: session.runtime, isEpisode: isEpisode)
        let started = Date()
        var failures = 0
        var nextCheck = Date()
        while !Task.isCancelled {
            guard let current = try? await client.torrent(hash: hash) else {
                // Движок не ответил разок — не повод бросать.
                failures += 1
                if failures >= 10 {
                    stage = .failed("Движок перестал отвечать. Попробуйте ещё раз.")
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            failures = 0
            torrent = current
            track(current)
            let waited = Date().timeIntervalSince(started)
            if BufferPolicy.enoughToStart(
                preloaded: current.preloadedBytes, preloadSize: current.preloadSize,
                speed: current.downloadSpeed, bitrate: bitrate, waited: waited
            ) {
                stage = .ready
                return
            }
            // Скорость стоит на нуле, а переходить не на что — один раз
            // переоткрываем раздачи сами: свежий опрос трекеров и новые
            // соединения часто оживляют замолчавшую раздачу.
            if !autoReconnected, !manualPick, current.downloadSpeed < 1024, !hasRunnerUp,
               let stuckSince, Date().timeIntervalSince(stuckSince) > 25 {
                autoReconnected = true
                nextNote = "Раздача замолчала — переподключились"
                attempt += 1
                return
            }
            // Раздача медленнее фильма — раз в три секунды смотрим, нет
            // ли живее среди открытых, а если нет — открываем следующие
            // непроверенные того же перевода.
            // Не `Date() >= nextCheck`: новый SDK собирает этот оператор в вызов
            // Foundation, которого нет в бете iOS 27.2, — приложение падало.
            if switches < 3, !manualPick, nextCheck.timeIntervalSinceNow <= 0,
               BufferPolicy.isTooSlow(speed: current.downloadSpeed, bitrate: bitrate, waited: waited) {
                nextCheck = Date().addingTimeInterval(3)
                // Докладывали раньше — их список файлов мог уже прийти.
                await race?.refresh()
                if hasRunnerUp {
                    await switchToRunnerUp(manual: false)
                    // Смена раздачи перезапустит эту задачу с новым ключом.
                    if activeHash != hash { return }
                }
                await reinforce()
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Ширина экрана — откуда вылетает кнопка загрузки, если её место ещё
    /// не измерено.
    private static var screenWidth: CGFloat {
        #if os(iOS)
        UIScreen.main.bounds.width
        #else
        NSScreen.main?.frame.width ?? 1200
        #endif
    }

    /// Выгружает раздачи из памяти, чтобы не греть устройство впустую.
    private func release() {
        race?.drop()
        guard let client, let hash = activeHash ?? torrent?.hash else { return }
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
    static func seeders(_ n: Int) -> String { "\(n) " + form(n, "сид", "сида", "сидов") }
}
