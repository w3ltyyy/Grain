import SwiftUI
import GrainCore
import GrainRelease
import GrainMetadata
import GrainLibrary
import GrainIndexers

/// Лист «Скачать» из карточки: фильм целиком или серии списком.
///
/// У сериала отмечаются любые серии любых сезонов; перевод и качество — одни
/// на всё выбранное. Раздачи открываются потом, в очереди: лист только
/// собирает план и сразу закрывается.
struct DownloadSheet: View {
    let item: MediaSummary
    /// Сезоны сериала; у фильма пусто.
    let seasons: [SeasonSummary]
    let runtime: Int?
    let remembered: ChoiceMemory.Choice?
    let loadSeason: (Int) async -> SeasonDetails?
    let candidates: (Int?) async throws -> [TorrentCandidate]

    @Environment(AppModel.self) private var model
    private let close = DismissSurface()
    @State private var season: Int
    @State private var loaded: [Int: SeasonDetails] = [:]
    @State private var selected: Set<EpisodeTarget> = []
    @State private var options: WatchOptions?
    @State private var choice: ChoiceMemory.Choice?
    @State private var error: String?
    @State private var notice: String?
    @State private var attempt = 0
    @State private var choosing = false
    @State private var working = false
    @State private var detent: PresentationDetent
    @State private var filmColor: Color?
    @State private var scrollY: CGFloat = 0

    private static let compact = PresentationDetent.height(440)
    private static var frameHeight: CGFloat { GPlatform.isMac ? 200 : 172 }

    init(
        item: MediaSummary, seasons: [SeasonSummary], season: Int, preselected: EpisodeTarget? = nil,
        runtime: Int?, remembered: ChoiceMemory.Choice?,
        loadSeason: @escaping (Int) async -> SeasonDetails?,
        candidates: @escaping (Int?) async throws -> [TorrentCandidate]
    ) {
        self.item = item
        self.seasons = seasons
        self.runtime = runtime
        self.remembered = remembered
        self.loadSeason = loadSeason
        self.candidates = candidates
        _season = State(initialValue: season)
        _choice = State(initialValue: remembered)
        _selected = State(initialValue: preselected.map { [$0] } ?? [])
        _detent = State(initialValue: item.kind == .tv ? .large : Self.compact)
    }

    private var isShow: Bool { item.kind == .tv }
    private var titleKey: String { "\(item.kind.rawValue):\(item.id)" }
    private var downloads: DownloadManager { model.downloads }

    // MARK: - Что скачать

    /// Перевод и качество: выбранные в листе, иначе запомненные, иначе
    /// лучшие. Запомненного перевода в этом сезоне нет — берётся лучший, и
    /// это видно в плашке.
    private var pick: (voice: WatchOptions.Voice, tier: WatchOptions.Tier)? {
        guard let options else { return nil }
        guard let voice = choice.flatMap({ $0.voiceKey == VoiceIdentity.unknown.key ? nil : options.voice($0.voiceKey) })
            ?? options.voices.first,
              let tier = choice.flatMap({ voice.tier($0.tier) }) ?? voice.tier(voice.recommendedTier) ?? voice.tiers.first
        else { return nil }
        return (voice, tier)
    }

    /// Выбранное без того, что уже скачано или стоит в очереди.
    private var pending: [EpisodeTarget] {
        selected
            .filter { downloads.record(titleKey: titleKey, season: $0.season, episode: $0.episode).map(Self.isFailed) ?? true }
            .sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
    }

    private var movieRecord: DownloadRecord? {
        isShow ? nil : downloads.record(titleKey: titleKey, season: nil, episode: nil)
    }

    private var expectedBytes: Int64 {
        guard let tier = pick?.tier else { return 0 }
        return isShow ? tier.best.watchedBytes * Int64(pending.count) : tier.best.sizeBytes
    }

    private static func isFailed(_ record: DownloadRecord) -> Bool {
        if case .failed = record.status { return true }
        return false
    }

    var body: some View {
        ZStack {
            if choosing, let options {
                WatchSheet(title: item.title, item: item, options: options, target: nil,
                           expanded: true, framePath: item.backdropPath, perEpisode: isShow,
                           actionTitle: String(localized: "Выбрать"), actionSymbol: "checkmark",
                           onBack: { show(choosing: false) }, initial: choice) { voice, tier in
                    choice = .init(voiceKey: voice.identity.key, tier: tier.tier)
                    notice = nil
                    show(choosing: false)
                }
                .transition(.opacity)
            } else {
                overview.transition(.opacity)
            }
        }
        .background(GColor.surface)
        .presentationDetents(isShow ? [.large] : [Self.compact, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(GColor.surface)
        .closableSheet(width: 600, height: isShow || choosing ? 760 : 420)
        .task(id: season) { await loadCurrentSeason() }
        .task(id: "\(season)-\(attempt)") { await search() }
        .task {
            let url = model.images.url(item.backdropPath, .backdropLarge)
            if let color = await FilmColor.of(url) { withAnimation(GMotion.cinematic) { filmColor = color } }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func show(choosing next: Bool) {
        withAnimation(GMotion.grow) {
            choosing = next
            detent = next || isShow ? .large : Self.compact
        }
    }

    // MARK: - Вид

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.l) {
                header
                source
                if let notice {
                    Label(notice, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(GColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
                if isShow { episodes }
            }
            .padding(.horizontal, GSpace.l + 4)
            .padding(.bottom, GSpace.l)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            scrollY = y
        }
        .background(alignment: .top) {
            SheetFrame(url: model.images.url(item.backdropPath, .backdropLarge), height: Self.frameHeight, scrollY: scrollY)
        }
        .safeAreaInset(edge: .bottom) { dock }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(GColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text("Загрузка")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(GColor.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: Self.frameHeight, alignment: .bottomLeading)
    }

    /// Перевод и качество плашкой; нажатие — выбрать другие.
    @ViewBuilder
    private var source: some View {
        if let error {
            HStack(spacing: GSpace.m) {
                Text(error)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(GColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                GButton(String(localized: "Повторить"), variant: .secondary, size: .small) {
                    self.error = nil
                    attempt += 1
                }
                .fixedSize()
            }
            .modifier(SourcePlate())
        } else if let pick {
            SourceRow(voice: pick.voice, tier: pick.tier, isEpisode: isShow) { show(choosing: true) }
        } else {
            SearchingRow()
        }
    }

    // MARK: - Серии

    private var currentEpisodes: [Episode] { loaded[season]?.episodes ?? [] }

    /// Серии, которые можно отметить: вышедшие и ещё не скачанные.
    private var selectable: [EpisodeTarget] {
        currentEpisodes.filter { !ReleaseDate.isFuture($0.airDate) }
            .map { EpisodeTarget(season: $0.seasonNumber, episode: $0.episodeNumber) }
            .filter { downloads.record(titleKey: titleKey, season: $0.season, episode: $0.episode).map(Self.isFailed) ?? true }
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            if seasons.count > 1 {
                SeasonPicker(seasons: seasons, selection: $season, inset: GSpace.l + 4) { number in
                    let count = seasons.first { $0.seasonNumber == number }?.episodeCount ?? 0
                    return count > 0 && downloads.records(titleKey: titleKey)
                        .filter { $0.season == number && $0.isFinished }.count >= count
                }
            }
            HStack {
                Text("Серии")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                Spacer()
                if !selectable.isEmpty {
                    let all = selectable.allSatisfy(selected.contains)
                    GButton(all ? String(localized: "Снять выбор") : String(localized: "Выбрать сезон"), variant: .secondary, size: .small) {
                        withAnimation(GMotion.snappy) {
                            if all { selected.subtract(selectable) } else { selected.formUnion(selectable) }
                        }
                    }
                    .fixedSize()
                }
            }
            VStack(spacing: 2) {
                if loaded[season] == nil {
                    ForEach(0..<6, id: \.self) { _ in
                        SkeletonBlock(cornerRadius: GRadius.l).frame(height: 64)
                    }
                }
                ForEach(currentEpisodes) { episode in
                    EpisodePickRow(
                        episode: episode,
                        url: model.images.url(episode.stillPath ?? item.backdropPath, .still),
                        record: downloads.record(titleKey: titleKey, season: episode.seasonNumber, episode: episode.episodeNumber),
                        isSelected: selected.contains(EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber))
                    ) {
                        toggle(EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber))
                    }
                }
            }
            .padding(.horizontal, -10)
        }
    }

    private func toggle(_ target: EpisodeTarget) {
        withAnimation(GMotion.snappy) {
            if selected.contains(target) { selected.remove(target) } else { selected.insert(target) }
        }
        notice = nil
    }

    // MARK: - Кнопка

    private var dock: some View {
        VStack(spacing: GSpace.s) {
            if let record = movieRecord, !Self.isFailed(record) {
                MovieRecordControls(record: record, tint: filmColor) { close() }
            } else {
                Button { Task { await start() } } label: {
                    HStack(spacing: GSpace.s + 2) {
                        if working {
                            GSpinner(size: 18)
                        } else {
                            Image(systemName: "arrow.down").font(.system(size: 17, weight: .bold))
                        }
                        Text(buttonTitle)
                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FilmButtonStyle(tint: filmColor, height: 56, isDimmed: !canStart))
                .disabled(!canStart || working)
            }
        }
        .animation(GMotion.snappy, value: selected)
        .padding(.horizontal, GSpace.l + 4)
        .padding(.top, GSpace.m + 2)
        .padding(.bottom, GPlatform.isMac ? GSpace.l + 4 : GSpace.s + 2)
        .background {
            LinearGradient(
                stops: [.init(color: GColor.surface.opacity(0), location: 0), .init(color: GColor.surface, location: 0.28)],
                startPoint: .top, endPoint: .bottom
            )
            .padding(.top, -24)
            .ignoresSafeArea()
        }
    }

    private var canStart: Bool { pick != nil && (!isShow || !pending.isEmpty) }

    /// «Скачать 5 серий · 12 ГБ».
    private var buttonTitle: String {
        guard pick != nil else { return String(localized: "Скачать") }
        guard isShow else { return String(localized: "Скачать · \(WatchSheet.sizeLabel(expectedBytes))") }
        guard !pending.isEmpty else { return String(localized: "Выберите серии") }
        let count = pending.count
        return String(localized: "Скачать \(count) \(Plural.form(count, "серию", "серии", "серий")) · ≈\(WatchSheet.sizeLabel(expectedBytes))")
    }

    // MARK: - Данные

    private func loadCurrentSeason() async {
        guard isShow, loaded[season] == nil else { return }
        let details = await loadSeason(season)
        withAnimation(GMotion.snappy) {
            loaded[season] = details ?? SeasonDetails.empty(season)
        }
    }

    private func search() async {
        do {
            let found = try await candidates(isShow ? season : nil)
            guard !Task.isCancelled else { return }
            let built = build(from: found, season: isShow ? season : nil, episode: nil)
            withAnimation(GMotion.snappy) {
                options = built
                error = built.isEmpty ? String(localized: "Раздач не найдено") : nil
            }
        } catch is CancellationError {
        } catch let failure as IndexerErrorMessage {
            error = failure.message
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    private func build(from found: [TorrentCandidate], season: Int?, episode: Int?) -> WatchOptions {
        WatchOptionsBuilder().build(
            from: found, preferences: model.preferences,
            remembered: choice?.voiceKey, learned: model.memory.learned,
            season: season, episode: episode,
            preferring: model.memory.pinnedSource(for: titleKey),
            nativeRussian: VoiceIdentity.isRussianTitle(item.originalTitle)
        )
    }

    /// Собирает план и ставит его в очередь. Серии, для которых выбранного
    /// перевода нет, не подменяются другим: лист скажет, какие это.
    private func start() async {
        guard let pick else { return }
        working = true
        defer { working = false }
        notice = nil
        var plans: [DownloadPlan] = []
        var missing: [EpisodeTarget] = []
        do {
            if isShow {
                for (number, targets) in Dictionary(grouping: pending, by: \.season).sorted(by: { $0.key < $1.key }) {
                    let found = try await candidates(number)
                    let length = loaded[number]?.typicalRuntime
                    for target in targets.sorted(by: { $0.episode < $1.episode }) {
                        let options = build(from: found, season: target.season, episode: target.episode)
                        guard let voice = options.voice(pick.voice.identity.key),
                              let tier = voice.tier(pick.tier.tier) ?? voice.tier(voice.recommendedTier) ?? voice.tiers.first
                        else {
                            missing.append(target)
                            continue
                        }
                        plans.append(plan(voice, tier, target: target, runtime: length))
                    }
                }
            } else {
                plans = [plan(pick.voice, pick.tier, target: nil, runtime: runtime)]
            }
            try downloads.enqueue(plans)
        } catch let failure as DownloadManager.EnqueueError {
            withAnimation(GMotion.snappy) { notice = failure.message }
            return
        } catch let failure as IndexerErrorMessage {
            withAnimation(GMotion.snappy) { notice = failure.message }
            return
        } catch {
            withAnimation(GMotion.snappy) { notice = error.localizedDescription }
            return
        }
        if !plans.isEmpty {
            model.memory.record(.init(voiceKey: pick.voice.identity.key, tier: pick.tier.tier), for: titleKey,
                                deliberate: choice?.voiceKey != remembered?.voiceKey)
            DownloadAlerts.requestPermission()
        }
        guard missing.isEmpty else {
            withAnimation(GMotion.snappy) {
                selected = Set(missing)
                let list = missing.map { seasons.count > 1 ? "S\($0.season)E\($0.episode)" : "\($0.episode)" }
                notice = String(localized: "В этом переводе нет серий: \(list.joined(separator: ", "))")
            }
            return
        }
        close()
    }

    private func plan(
        _ voice: WatchOptions.Voice, _ tier: WatchOptions.Tier, target: EpisodeTarget?, runtime: Int?
    ) -> DownloadPlan {
        let session = WatchSession(
            item: item, candidate: tier.best, target: target, voice: voice.identity.label,
            alternates: Array(tier.alternatives.prefix(5)), reserves: [], runtime: runtime
        )
        let quality = [voice.identity.displayLabel, tier.tier.label].joined(separator: " · ")
        return DownloadPlan(
            session: session,
            details: target.map { PlaybackBuilder.label(season: $0.season, episode: $0.episode) } ?? quality,
            expectedBytes: target == nil ? tier.best.sizeBytes : tier.best.watchedBytes
        )
    }
}

// MARK: - Части

/// Перевод и качество плашкой — в окне серии и в листе загрузки.
struct SourceRow: View {
    let voice: WatchOptions.Voice
    let tier: WatchOptions.Tier
    let isEpisode: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: GSpace.m) {
                SignalBars(level: SourceHealth.level(seeders: tier.peakSeeders, health: tier.health), size: 18)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voice.identity.displayLabel)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(details)
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Изменить")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GColor.textSecondary)
                    .fixedSize()
            }
            .modifier(SourcePlate())
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.98))
    }

    private var details: String {
        var parts = [tier.tier.label]
        if let range = tier.best.parsed.dynamicRange, range != .sdr { parts.append(range.label) }
        parts.append(WatchSheet.episodeSize(tier.best, isEpisode: isEpisode))
        return parts.joined(separator: " · ")
    }
}

/// Серия в листе загрузки: кадр, номер с названием и отметка справа.
private struct EpisodePickRow: View {
    @Environment(AppModel.self) private var model
    let episode: Episode
    let url: URL?
    let record: DownloadRecord?
    let isSelected: Bool
    let action: () -> Void

    private var isFailed: Bool {
        if case .failed = record?.status { return true }
        return false
    }
    private var isFuture: Bool { ReleaseDate.isFuture(episode.airDate) }
    private var isLocked: Bool { isFuture || (record != nil && !isFailed) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: GSpace.m) {
                RemoteImage(url: url)
                    .frame(width: 92, height: 52)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .opacity(isFuture ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(episode.episodeNumber). \(episode.name)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(isFailed ? GColor.warning : GColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: GSpace.s)
                mark
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                    .fill(GColor.raised.opacity(isSelected && !isLocked ? 1 : 0))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .disabled(isLocked)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var detail: String {
        if isFuture, let date = episode.airDate.flatMap(ReleaseDate.parse) { return String(localized: "Выйдет \(ReleaseDate.short(date))") }
        switch record?.status {
        case .finished: return String(localized: "Загружено")
        case .downloading: return String(localized: "Загрузка \(Int((record.map(model.downloads.fresh)?.fraction ?? 0) * 100)) %")
        case .queued: return String(localized: "В очереди")
        case .paused: return String(localized: "Пауза")
        case .failed(let message): return message
        case nil: return episode.runtime.map { String(localized: "\($0) мин") } ?? " "
        }
    }

    @ViewBuilder
    private var mark: some View {
        if let record, !isFailed {
            DownloadRing(record: record).frame(width: 26, height: 26)
        } else if isFuture {
            Image(systemName: "lock.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(GColor.textTertiary)
                .frame(width: 26, height: 26)
        } else {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .black))
                .foregroundStyle(GColor.onPrimary)
                .opacity(isSelected ? 1 : 0)
                .frame(width: 26, height: 26)
                .background(isSelected ? GColor.primaryFill : GColor.textPrimary.opacity(0.14), in: .circle)
                .scaleEffect(isSelected ? 1 : 0.92)
                .animation(GMotion.snappy, value: isSelected)
        }
    }
}

/// Состояние загрузки кружком: кольцо — сколько скачано, внутри — что
/// происходит. Готово — залитый круг с галочкой.
struct DownloadRing: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    var onImage = false

    /// Ход загрузки — свой, чтобы экран вокруг не перерисовывался.
    private var live: DownloadRecord { model.downloads.fresh(record) }

    private var ink: Color { onImage ? .white : GColor.textPrimary }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let width = max(2.5, side * 0.12)
            ZStack {
                if record.isFinished {
                    Circle().fill(onImage ? .white : GColor.primaryFill)
                    Image(systemName: "checkmark")
                        .font(.system(size: side * 0.46, weight: .black))
                        .foregroundStyle(onImage ? Color(white: 0.07) : GColor.onPrimary)
                } else {
                    Circle().stroke(ink.opacity(0.2), lineWidth: width).padding(width / 2)
                    Circle()
                        .trim(from: 0, to: max(0.02, live.fraction))
                        .stroke(ink, style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(width / 2)
                        .animation(.smooth(duration: 0.5), value: live.fraction)
                    Image(systemName: symbol)
                        .font(.system(size: side * 0.36, weight: .heavy))
                        .foregroundStyle(ink)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch record.status {
        case .paused: "pause.fill"
        case .failed: "exclamationmark"
        default: "arrow.down"
        }
    }
}

/// Фильм уже в загрузках: полоса и управление прямо в листе.
private struct MovieRecordControls: View {
    @Environment(AppModel.self) private var model
    let record: DownloadRecord
    let tint: Color?
    let close: () -> Void
    /// Ход загрузки — свой, чтобы список вокруг не перерисовывался.
    private var live: DownloadRecord { model.downloads.fresh(record) }

    var body: some View {
        VStack(spacing: GSpace.m) {
            if record.isFinished {
                Button {
                    close()
                    model.player.play(PlaybackBuilder.local(record, model: model))
                } label: {
                    HStack(spacing: GSpace.s + 2) {
                        Image(systemName: "play.fill").font(.system(size: 17, weight: .bold))
                        Text("Смотреть").font(.system(size: 17, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FilmButtonStyle(tint: tint, height: 56))
            } else {
                HStack {
                    Text("\(Int(live.fraction * 100)) %")
                        .font(.system(size: 17, weight: .bold).monospacedDigit())
                        .contentTransition(.numericText(value: live.fraction))
                    Spacer()
                    Text(DownloadText.status(live, speed: model.downloads.speed, hold: model.downloads.hold))
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                .foregroundStyle(GColor.textPrimary)
                GProgressBar(live.fraction, tint: GColor.textPrimary, height: 8)
            }
            HStack(spacing: GSpace.s) {
                if !record.isFinished {
                    GButton(record.isActive ? String(localized: "Пауза") : String(localized: "Продолжить"),
                            symbol: record.isActive ? "pause.fill" : "arrow.down",
                            variant: .secondary, size: .large, fullWidth: true) {
                        record.isActive ? model.downloads.pause(record) : model.downloads.resume(record)
                    }
                }
                GButton(String(localized: "Удалить"), symbol: "trash.fill", variant: .destructive, size: .large, fullWidth: true) {
                    withAnimation(GMotion.snappy) { model.downloads.delete(record) }
                }
            }
        }
    }
}

extension SeasonDetails {
    /// Сезон, который каталог не отдал.
    static func empty(_ number: Int) -> SeasonDetails { SeasonDetails(seasonNumber: number, episodes: []) }
}
