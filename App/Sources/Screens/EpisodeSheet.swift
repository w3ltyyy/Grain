import SwiftUI
import GrainCore
import GrainRelease
import GrainMetadata
import GrainLibrary
import GrainIndexers

/// Серия перед запуском: что это за серия и откуда она пойдёт.
///
/// Раздачи ищутся, пока лист открывается. Предложенный источник — тот,
/// что закреплён за сериалом, иначе запомненный перевод и качество. Если
/// запомненного перевода для этой серии нет, лист говорит об этом прямо,
/// а не подменяет его молча. Всё можно поменять до запуска.
struct EpisodeSheet: View {
    let item: MediaSummary
    let episode: Episode
    let progress: WatchProgress?
    let remembered: ChoiceMemory.Choice?
    let pinned: TorrentCandidate?
    let load: () async throws -> WatchOptions
    let onStart: (WatchOptions.Voice, WatchOptions.Tier) -> Void
    let onResume: (WatchProgress) -> Void

    @Environment(AppModel.self) private var model
    @State private var options: WatchOptions?
    @State private var error: String?
    @State private var choosing = false

    private var target: EpisodeTarget { EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber) }

    /// Запомненного перевода для серии нет — запускать другой молча нельзя.
    private var voiceMissing: Bool {
        guard let remembered, let options else { return false }
        return options.voice(remembered.voiceKey) == nil
    }

    /// Главное действие: запуск, а если прежнего перевода нет — выбор.
    private func primary() {
        if voiceMissing {
            choosing = true
        } else if let suggestion {
            onStart(suggestion.voice, suggestion.tier)
        }
    }

    /// Предложенный запуск и, если пришлось отступить от запомненного, почему.
    private var suggestion: (voice: WatchOptions.Voice, tier: WatchOptions.Tier, notice: String?)? {
        guard let options, let first = options.voices.first else { return nil }
        if let remembered {
            if let voice = options.voice(remembered.voiceKey),
               let tier = voice.tier(remembered.tier) ?? voice.tier(voice.recommendedTier) ?? voice.tiers.first {
                let notice = tier.tier != remembered.tier
                    ? "\(remembered.tier.label) для этой серии нет — будет \(tier.tier.label)"
                    : nil
                return (voice, tier, notice)
            }
            let fallbackTier = first.tier(first.recommendedTier) ?? first.tiers[0]
            let name = Self.voiceName(remembered.voiceKey)
            return (first, fallbackTier, "«\(name)» для этой серии не нашлось — выберите перевод сами")
        }
        let tier = first.tier(first.recommendedTier) ?? first.tiers[0]
        return (first, tier, nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    source
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) { actions }
            .navigationDestination(isPresented: $choosing) {
                if let options {
                    WatchSheet(title: item.title, item: item, options: options, target: target,
                               expanded: true, initial: remembered) { voice, tier in
                        onStart(voice, tier)
                    }
                    .inlineNavigationTitle()
                }
            }
        }
        .task { await fetch() }
    }

    // MARK: - Серия

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            CatalogImage(url: model.images.url(episode.stillPath ?? item.backdropPath, .backdrop))
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.fraction > 0.01 {
                        ProgressBar(fraction: progress.fraction)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text("Сезон \(episode.seasonNumber) · Серия \(episode.episodeNumber)")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                Text(episode.name)
                    .font(.title2.weight(.bold))
                if let runtime = episode.runtime, runtime > 0 {
                    Text("\(runtime) мин")
                        .font(.subheadline)
                        .foregroundStyle(Palette.tertiary)
                }
            }
            if !episode.overview.isEmpty {
                Text(episode.overview)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Источник

    @ViewBuilder
    private var source: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Откуда")
                .font(.headline)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Palette.warn)
            } else if options == nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Ищем раздачи…")
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.vertical, 6)
            } else if let suggestion {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(suggestion.voice.identity.label)
                            .font(.body.weight(.semibold))
                        Spacer()
                        Text(suggestion.tier.tier.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                    }
                    Text(details(suggestion.tier.best))
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                    if suggestion.tier.isPinned || suggestion.tier.best.infoHash == pinned?.infoHash {
                        Label("Та же раздача, что у прошлых серий", systemImage: "link")
                            .font(.footnote)
                            .foregroundStyle(Palette.seed)
                    }
                    if let notice = suggestion.notice {
                        Label(notice, systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(Palette.warn)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface, in: .rect(cornerRadius: 14, style: .continuous))
            } else {
                Text("Раздач для этой серии не нашлось.")
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    private func details(_ candidate: TorrentCandidate) -> String {
        var parts = [candidate.sizeLabel]
        parts.append(candidate.health == .unknown ? "сиды: нет данных" : "\(candidate.seeders) сидов")
        parts.append(candidate.tracker.label)
        if candidate.parsed.seasons.count > 1 { parts.append("все сезоны в одной раздаче") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Кнопки

    private var actions: some View {
        VStack(spacing: 10) {
            if let progress, let position = progress.resumePosition {
                Button { onResume(progress) } label: {
                    AccentButtonLabel(title: "Продолжить с \(Self.clock(position))", systemImage: "play.fill")
                }
                .buttonStyle(.pressable(scale: 0.97))
                Button { primary() } label: {
                    Text(voiceMissing ? "Выбрать перевод" : "Смотреть сначала")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Palette.surface, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressable(scale: 0.97))
                .disabled(suggestion == nil)
            } else {
                Button { primary() } label: {
                    AccentButtonLabel(
                        title: options == nil ? "Ищем раздачи…" : (voiceMissing ? "Выбрать перевод" : "Смотреть"),
                        isBusy: options == nil && error == nil,
                        isDimmed: suggestion == nil
                    )
                }
                .buttonStyle(.pressable(scale: 0.97))
                .disabled(suggestion == nil)
            }
            Button("Изменить озвучку или качество") { choosing = true }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .disabled(options?.isEmpty ?? true)
                .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    private func fetch() async {
        do {
            let loaded = try await load()
            withAnimation(Motion.spring) { options = loaded }
            if loaded.isEmpty { error = "Раздач для этой серии не нашлось." }
        } catch let failure as IndexerErrorMessage {
            error = failure.message
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private static func voiceName(_ key: String) -> String {
        key.hasPrefix("studio:") ? String(key.dropFirst("studio:".count)).capitalized : "выбранный перевод"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Ошибка с готовым текстом для зрителя.
protocol IndexerErrorMessage: Error {
    var message: String { get }
}

extension IndexerError: IndexerErrorMessage {}
