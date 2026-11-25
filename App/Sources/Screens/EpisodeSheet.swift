import SwiftUI
import GrainCore
import GrainRelease
import GrainMetadata
import GrainLibrary
import GrainIndexers

/// Серия перед запуском: что это за серия и откуда она пойдёт.
///
/// Раздачи ищутся, пока окно открывается. Предложенный источник — тот,
/// что закреплён за сериалом, иначе запомненный перевод и качество. Если
/// запомненного перевода для этой серии нет, окно говорит об этом прямо,
/// а не подменяет его молча. «Изменить» превращает окно в выбор озвучки на
/// месте, без перехода на другой экран.
struct EpisodeSheet: View {
    let item: MediaSummary
    let episode: Episode
    let progress: WatchProgress?
    let remembered: ChoiceMemory.Choice?
    let load: () async throws -> WatchOptions
    let onStart: (WatchOptions.Voice, WatchOptions.Tier) -> Void
    let onResume: (WatchProgress) -> Void
    /// Скачать эту серию выбранным переводом.
    let onDownload: (WatchOptions.Voice, WatchOptions.Tier) -> Void

    @Environment(AppModel.self) private var model
    private let close = DismissSurface()
    @State private var options: WatchOptions?
    @State private var error: String?
    @State private var attempt = 0
    @State private var choosing = false
    @State private var detent = Self.compact
    @State private var filmColor: Color?
    @State private var scrollY: CGFloat = 0

    private static let compact = PresentationDetent.height(640)
    /// Невышедшая серия: кроме описания показывать нечего.
    private static let short = PresentationDetent.height(480)
    private static var frameHeight: CGFloat { GPlatform.isMac ? 250 : 236 }

    private var target: EpisodeTarget { EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber) }
    private var framePath: String? { episode.stillPath ?? item.backdropPath }
    private var titleKey: String { "\(item.kind.rawValue):\(item.id)" }
    private var record: DownloadRecord? {
        model.downloads.record(titleKey: titleKey, season: target.season, episode: target.episode)
    }
    /// Скачанный файл: играет с диска, раздачи для него не нужны.
    private var local: DownloadRecord? {
        model.downloads.finished(titleKey: titleKey, season: target.season, episode: target.episode)
    }

    /// Запомненного перевода для серии нет — запускать другой молча нельзя.
    private var voiceMissing: Bool {
        guard let remembered, let options else { return false }
        return options.voice(remembered.voiceKey) == nil
    }

    /// Серия ещё не вышла: искать раздачи незачем.
    private var releaseTitle: String? {
        guard ReleaseDate.isFuture(episode.airDate), let date = episode.airDate.flatMap(ReleaseDate.parse) else { return nil }
        return String(localized: "Выйдет \(ReleaseDate.short(date))")
    }

    /// Предложенный запуск и, если пришлось отступить от запомненного, почему.
    private var suggestion: (voice: WatchOptions.Voice, tier: WatchOptions.Tier, notice: String?)? {
        guard let options, let first = options.voices.first else { return nil }
        if let remembered {
            if let voice = options.voice(remembered.voiceKey),
               let tier = voice.tier(remembered.tier) ?? voice.tier(voice.recommendedTier) ?? voice.tiers.first {
                let notice = tier.tier != remembered.tier
                    ? String(localized: "\(remembered.tier.label) для этой серии нет")
                    : nil
                return (voice, tier, notice)
            }
            let fallbackTier = first.tier(first.recommendedTier) ?? first.tiers[0]
            let name = Self.voiceName(remembered.voiceKey)
            return (first, fallbackTier, String(localized: "Перевод «\(name)» для этой серии не найден"))
        }
        let tier = first.tier(first.recommendedTier) ?? first.tiers[0]
        return (first, tier, nil)
    }

    var body: some View {
        ZStack {
            if choosing, let options {
                WatchSheet(title: episode.name, item: item, options: options, target: target,
                           expanded: true, framePath: framePath, onBack: { show(choosing: false) },
                           initial: remembered) { voice, tier in
                    onStart(voice, tier)
                }
                .transition(.opacity)
            } else {
                overview.transition(.opacity)
            }
        }
        .background(GColor.surface)
        .presentationDetents(releaseTitle == nil ? [Self.compact, .large] : [Self.short], selection: $detent)
        .onAppear { if releaseTitle != nil { detent = Self.short } }
        .presentationDragIndicator(.visible)
        .presentationBackground(GColor.surface)
        .closableSheet(width: 600, height: choosing ? 760 : releaseTitle == nil ? 620 : 480)
        .task(id: attempt) { await fetch() }
        .task {
            let url = model.images.url(item.backdropPath, .backdropLarge)
            if let color = await FilmColor.of(url) { withAnimation(GMotion.cinematic) { filmColor = color } }
        }
    }

    private func show(choosing next: Bool) {
        withAnimation(GMotion.grow) {
            choosing = next
            detent = next ? .large : Self.compact
        }
    }

    // MARK: - Серия

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.l) {
                header
                // Сначала то, от чего зависит запуск: предупреждение под длинным
                // описанием пряталось за кнопкой.
                if releaseTitle == nil { source }
                if !episode.overview.isEmpty {
                    Text(episode.overview)
                        .font(.system(size: 15))
                        .foregroundStyle(GColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, GSpace.l + 4)
            .padding(.bottom, GSpace.l)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            scrollY = y
        }
        .background(alignment: .top) {
            SheetFrame(url: model.images.url(framePath, .backdropLarge), height: Self.frameHeight, scrollY: scrollY)
        }
        .safeAreaInset(edge: .bottom) { actions }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(episode.name)
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(GColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(GColor.textSecondary)
            if let progress, !progress.isFinished, progress.fraction > 0.01 {
                GProgressBar(progress.fraction, height: 4)
                    .padding(.top, GSpace.s)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.frameHeight, alignment: .bottomLeading)
    }

    private var subtitle: String {
        var parts = [String(localized: "Сезон \(episode.seasonNumber)"), String(localized: "Серия \(episode.episodeNumber)")]
        if let runtime = episode.runtime, runtime > 0 { parts.append(String(localized: "\(runtime) мин")) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Источник

    /// Перевод и качество плашкой; нажатие — выбрать другие.
    @ViewBuilder
    private var source: some View {
        if let local {
            HStack(spacing: GSpace.m) {
                DownloadRing(record: local).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Загружено")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Text([local.voice.map(VoiceIdentity.display), DownloadText.size(local.totalBytes)].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .modifier(SourcePlate())
        } else if let error {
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
        } else if let suggestion {
            VStack(alignment: .leading, spacing: GSpace.m) {
                SourceRow(voice: suggestion.voice, tier: suggestion.tier, isEpisode: true) { show(choosing: true) }
                if let notice = suggestion.notice {
                    Label(notice, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(GColor.warning)
                }
            }
            .transition(.opacity)
        } else {
            SearchingRow()
        }
    }

    // MARK: - Кнопки

    private var actions: some View {
        VStack(spacing: GSpace.s + 2) {
            if let progress, let position = progress.resumePosition {
                HStack(spacing: GSpace.s) {
                    Button {
                        if let local { play(local, fromStart: false) } else { onResume(progress) }
                    } label: { label(String(localized: "Продолжить с \(Self.clock(position))"), "play.fill") }
                        .buttonStyle(FilmButtonStyle(tint: filmColor, height: 56))
                    downloadButton
                }
                GButton(voiceMissing && local == nil ? String(localized: "Выбрать перевод") : String(localized: "Смотреть сначала"),
                        variant: .secondary, size: .large, fullWidth: true) {
                    primary()
                }
                .disabled(suggestion == nil && local == nil)
            } else if let releaseTitle {
                label(releaseTitle, "lock.fill")
                    .foregroundStyle(GColor.textSecondary)
                    .frame(minHeight: 56)
                    .background(GColor.raised, in: .capsule)
            } else {
                let choose = voiceMissing && local == nil
                let ready = suggestion != nil || local != nil
                HStack(spacing: GSpace.s) {
                    Button { primary() } label: {
                        label(choose ? String(localized: "Выбрать перевод") : String(localized: "Смотреть"), choose ? "waveform" : "play.fill")
                    }
                    .buttonStyle(FilmButtonStyle(tint: filmColor, height: 56, isDimmed: !ready))
                    .disabled(!ready)
                    if !choose { downloadButton }
                }
            }
        }
        .animation(GMotion.snappy, value: suggestion == nil)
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

    private func label(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: GSpace.s + 2) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
            Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    /// Круглая кнопка загрузки рядом с «Смотреть»: скачать, а дальше —
    /// пауза и удаление.
    @ViewBuilder
    private var downloadButton: some View {
        if let record {
            Menu {
                if record.isActive {
                    Button("Пауза", systemImage: "pause") { model.downloads.pause(record) }
                } else if !record.isFinished {
                    Button("Продолжить", systemImage: "arrow.down") { model.downloads.resume(record) }
                }
                Button("Удалить загрузку", systemImage: "trash", role: .destructive) { model.downloads.delete(record) }
            } label: {
                Group {
                    if record.isFinished {
                        Image(systemName: "checkmark")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(GColor.textPrimary)
                    } else {
                        DownloadRing(record: record).frame(width: 26, height: 26)
                    }
                }
                .frame(width: 56, height: 56)
                .background(GColor.raised, in: .circle)
            }
            .menuStyle(.button)
            .buttonStyle(.pressable(scale: 0.9))
            .accessibilityLabel("Загрузка")
        } else {
            Button {
                if let suggestion { onDownload(suggestion.voice, suggestion.tier) }
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .frame(width: 56, height: 56)
                    .background(GColor.raised, in: .circle)
            }
            .buttonStyle(.pressable(scale: 0.9))
            .opacity(suggestion == nil ? 0.4 : 1)
            .disabled(suggestion == nil || voiceMissing)
            .accessibilityLabel("Скачать")
        }
    }

    private func play(_ record: DownloadRecord, fromStart: Bool) {
        close()
        model.player.play(PlaybackBuilder.local(record, model: model, fromStart: fromStart))
    }

    /// Главное действие: запуск, а если прежнего перевода нет — выбор.
    private func primary() {
        if let local {
            play(local, fromStart: progress?.resumePosition != nil)
        } else if voiceMissing {
            show(choosing: true)
        } else if let suggestion {
            onStart(suggestion.voice, suggestion.tier)
        }
    }

    private func fetch() async {
        guard releaseTitle == nil, local == nil else { return }
        do {
            let loaded = try await load()
            withAnimation(GMotion.snappy) {
                options = loaded
                if loaded.isEmpty { error = String(localized: "Раздач для этой серии нет") }
            }
        } catch is CancellationError {
        } catch let failure as IndexerErrorMessage {
            error = failure.message
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private static func voiceName(_ key: String) -> String {
        key.hasPrefix("studio:") ? String(key.dropFirst("studio:".count)).capitalized : String(localized: "выбранный")
    }

    static func clock(_ seconds: TimeInterval) -> String { PlayerTime.format(seconds) }
}

/// Плашка источника: одна высота у поиска, ошибки и найденного.
struct SourcePlate: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, GSpace.l)
            .padding(.vertical, GSpace.m)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(GColor.raised, in: .rect(cornerRadius: GRadius.xl, style: .continuous))
    }
}

/// Идёт поиск раздач. Если источник молчит дольше обычного — так и сказано:
/// крутящийся значок без слов похож на зависание.
struct SearchingRow: View {
    @State private var isSlow = false

    var body: some View {
        HStack(spacing: GSpace.m) {
            GSpinner(size: 18)
            Text(isSlow ? "Источник отвечает долго…" : "Поиск раздач")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(GColor.textSecondary)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
        }
        .modifier(SourcePlate())
        .task {
            guard (try? await Task.sleep(for: .seconds(8))) != nil else { return }
            withAnimation(GMotion.fade) { isSlow = true }
        }
    }
}

/// Ошибка с готовым текстом для зрителя.
protocol IndexerErrorMessage: Error {
    var message: String { get }
}

extension IndexerError: IndexerErrorMessage {}
