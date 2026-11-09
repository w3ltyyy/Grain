import SwiftUI
import GrainCore
import GrainRelease
import GrainMetadata

/// Лист «Как смотреть»: перевод, качество и раздача.
///
/// Главный вопрос зрителя — «с каким голосом и пойдёт ли быстро», поэтому
/// у каждого перевода, качества и раздачи видна живость: полоски сигнала,
/// как у сотовой сети. Переводы — сеткой в два столбца, чтобы в половине
/// экрана помещалось шесть, а не два. Раздачи выбранного качества видны
/// сразу, без «Подробнее»: нажатие запускает именно эту.
struct WatchSheet: View {
    let title: String
    let item: MediaSummary?
    let options: WatchOptions
    let target: EpisodeTarget?
    /// Почему лист открылся сам, а не запуск сразу: например, запомненного
    /// перевода для этого сезона нет.
    var notice: String? = nil
    let onStart: (WatchOptions.Voice, WatchOptions.Tier) -> Void

    @Environment(AppModel.self) private var model
    @State private var voiceKey: String
    @State private var tier: QualityTier
    @State private var showsAllVoices = false
    @State private var showsAllReleases = false
    @Namespace private var tierPill

    init(
        title: String,
        item: MediaSummary? = nil,
        options: WatchOptions,
        target: EpisodeTarget? = nil,
        notice: String? = nil,
        initial: ChoiceMemory.Choice?,
        onStart: @escaping (WatchOptions.Voice, WatchOptions.Tier) -> Void
    ) {
        self.title = title
        self.item = item
        self.options = options
        self.target = target
        self.notice = notice
        self.onStart = onStart
        // Запомненная «Озвучка не указана» — не выбор зрителя, первой
        // предлагаем понятную.
        let voice = initial.flatMap { $0.voiceKey == VoiceIdentity.unknown.key ? nil : options.voice($0.voiceKey) }
            ?? options.voices.first
        _voiceKey = State(initialValue: voice?.identity.key ?? "")
        let preferred = initial?.tier
        _tier = State(initialValue: preferred.flatMap { voice?.tier($0)?.tier }
                      ?? voice?.recommendedTier ?? .fullHD)
    }

    private var voice: WatchOptions.Voice? { options.voice(voiceKey) }
    private var selectedTier: WatchOptions.Tier? {
        voice?.tier(tier) ?? voice?.tier(voice?.recommendedTier ?? .unknown) ?? voice?.tiers.first
    }

    /// Шесть переводов видно сразу, остальное — по «Все».
    private var visibleVoices: [WatchOptions.Voice] {
        var list = showsAllVoices ? options.voices : Array(options.voices.prefix(6))
        if let voice, !list.contains(voice) { list.append(voice) }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.gCallout)
                        .foregroundStyle(GColor.warning)
                        .padding(GSpace.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GColor.warning.opacity(0.1), in: .rect(cornerRadius: GRadius.l, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(GColor.warning.opacity(0.25))
                        }
                }
                voices
                releases
            }
            .padding(.horizontal, GSpace.l + 4)
            .padding(.top, GSpace.xl + 2)
            .padding(.bottom, GSpace.xl)
        }
        .scrollIndicators(.hidden)
        // Качество и кнопка закреплены внизу: в половинной высоте листа
        // должны быть видны сразу и перевод, и качество, и «Смотреть».
        .safeAreaInset(edge: .bottom) { dock }
        .sensoryFeedback(.selection, trigger: voiceKey)
        .sensoryFeedback(.selection, trigger: tier)
        .onChange(of: voiceKey) {
            showsAllReleases = false
            // Сохраняем ступень, если она есть и в новой озвучке.
            if voice?.tier(tier) == nil {
                withAnimation(Motion.spring) { tier = voice?.recommendedTier ?? tier }
            }
        }
        .onChange(of: tier) { showsAllReleases = false }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(spacing: 14) {
            if let item {
                GPosterArt(image: model.images.url(item.posterPath, .posterSmall))
                    .frame(width: 46, height: 69)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Как смотреть").gEyebrowStyle()
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(2)
                if let target {
                    Text("Сезон \(target.season) · Серия \(target.episode)")
                        .font(.gCallout)
                        .foregroundStyle(GColor.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Перевод

    private var voices: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Озвучка")
                if options.voices.count > 6 {
                    GButton(showsAllVoices ? "Свернуть" : "Все \(options.voices.count)", variant: .ghost, size: .small) {
                        withAnimation(Motion.spring) { showsAllVoices.toggle() }
                    }
                    .fixedSize()
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Array(visibleVoices.enumerated()), id: \.element.id) { index, item in
                    voiceCell(item, isBest: index == 0)
                }
            }
        }
    }

    private func voiceCell(_ item: WatchOptions.Voice, isBest: Bool) -> some View {
        let selected = item.identity.key == voiceKey
        let peak = item.tiers.max { $0.peakSeeders < $1.peakSeeders }
        return Button {
            withAnimation(Motion.spring) { voiceKey = item.identity.key }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: Self.icon(item.identity.group))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(selected ? GColor.onPrimary : GColor.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(selected ? GColor.primaryFill : GColor.raised, in: .circle)
                    if isBest {
                        GBadge("Лучший")
                            .accessibilityLabel("Лучший выбор")
                    }
                    Spacer(minLength: 0)
                    SignalBars(level: peak.map { SourceHealth.level(seeders: $0.peakSeeders, health: $0.health) } ?? 0)
                }
                Text(item.identity.label)
                    .font(.gCardTitle)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.85)
                Text(voiceSubtitle(item))
                    .font(.gMicro.monospacedDigit())
                    .foregroundStyle(GColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? GColor.raised : GColor.surface,
                        in: .rect(cornerRadius: GRadius.l, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                    .strokeBorder(selected ? GColor.textPrimary.opacity(0.85) : GColor.hairline,
                                  lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.97))
    }

    /// «до Full HD · 41 сид» — лучшее качество и самая живая раздача.
    private func voiceSubtitle(_ voice: WatchOptions.Voice) -> String {
        let best = voice.bestTier?.label ?? ""
        let peak = voice.tiers.map(\.peakSeeders).max() ?? 0
        guard peak > 0 else { return "\(best) · сиды неизвестны" }
        return "до \(best) · \(Plural.seeders(peak))"
    }

    private static func icon(_ group: VoiceGroup) -> String {
        switch group {
        case .dubbing: "mic.fill"
        case .multi: "person.3.fill"
        case .two: "person.2.fill"
        case .single, .author: "person.fill"
        case .original: "globe"
        case .subtitles: "captions.bubble.fill"
        case .unknown: "waveform"
        }
    }

    // MARK: - Раздачи

    /// Раздачи выбранного перевода и качества. Первая — та, что запустится
    /// по «Смотреть»; остальные откроются вместе с ней как запасные.
    @ViewBuilder
    private var releases: some View {
        if let voice, let chosen = selectedTier {
            let all = chosen.all
            let shown = showsAllReleases ? Array(all.prefix(12)) : Array(all.prefix(3))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel(text: "Раздачи · \(chosen.tier.label)")
                    if all.count > 3 {
                        GButton(showsAllReleases ? "Свернуть" : "Все \(all.count)", variant: .ghost, size: .small) {
                            withAnimation(Motion.spring) { showsAllReleases.toggle() }
                        }
                        .fixedSize()
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.infoHash) { index, candidate in
                        Button {
                            onStart(voice, chosen.starting(with: candidate))
                        } label: {
                            releaseRow(candidate, isDefault: candidate.infoHash == chosen.best.infoHash)
                        }
                        .buttonStyle(.pressable(scale: 0.98))
                        if index < shown.count - 1 {
                            GDivider(inset: 50)
                        }
                    }
                }
                .background(GColor.surface, in: .rect(cornerRadius: GRadius.l, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                        .strokeBorder(GColor.hairline)
                }
                Text("Нажмите на раздачу, чтобы запустить именно её. Остальные откроются вместе с ней как запасные — если она застрянет, Grain перейдёт на живую.")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
            }
        }
    }

    private func releaseRow(_ candidate: TorrentCandidate, isDefault: Bool) -> some View {
        HStack(spacing: 12) {
            SignalBars(level: SourceHealth.level(candidate), size: 15)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(releaseTitle(candidate))
                    .font(.gCardTitle)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                Text(releaseDetails(candidate))
                    .font(.gCaption.monospacedDigit())
                    .foregroundStyle(GColor.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isDefault {
                GBadge("Основная")
            } else {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(GColor.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(.rect)
    }

    private func releaseTitle(_ candidate: TorrentCandidate) -> String {
        let label = candidate.parsed.shortLabel
        var parts = [label.isEmpty ? candidate.sizeLabel : label]
        if let range = candidate.parsed.dynamicRange, range != .sdr { parts.append(range.label) }
        return parts.joined(separator: " · ")
    }

    /// «Rutor · 24 ГБ, 13 сер. · 41 сид · 3 кач.»
    private func releaseDetails(_ candidate: TorrentCandidate) -> String {
        var size = candidate.sizeLabel
        if let range = candidate.parsed.episodes, range.count > 1 {
            size += ", \(range.count) сер."
        } else if candidate.parsed.seasons.count > 1 {
            size += ", \(candidate.parsed.seasons.count) сез."
        }
        let seeds = candidate.health == .unknown
            ? "сиды неизвестны"
            : "\(Plural.seeders(candidate.seeders)) · \(candidate.leechers) кач."
        return [candidate.tracker.label, size, seeds].joined(separator: " · ")
    }

    // MARK: - Низ: качество и запуск

    private var dock: some View {
        VStack(spacing: 12) {
            quality
            if let voice, let chosen = selectedTier, let livelier = voice.livelierTier(than: chosen) {
                // В выбранном качестве почти никто не раздаёт, а рядом есть
                // живое — говорим до нажатия, а не после двух минут ожидания.
                Button {
                    withAnimation(Motion.spring) { tier = livelier.tier }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tortoise.fill")
                        Text("Мало сидов. В \(livelier.tier.label) — \(Plural.seeders(livelier.peakSeeders))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text("Выбрать").fontWeight(.semibold).foregroundStyle(GColor.textPrimary)
                    }
                    .font(.gCaption)
                    .foregroundStyle(GColor.warning)
                    .padding(.horizontal, GSpace.m)
                    .padding(.vertical, 9)
                    .background(GColor.warning.opacity(0.1), in: .capsule)
                    .overlay { Capsule().strokeBorder(GColor.warning.opacity(0.2)) }
                }
                .buttonStyle(.pressable(scale: 0.98))
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            startButton
        }
        .animation(Motion.spring, value: tier)
        .animation(Motion.spring, value: voiceKey)
        .padding(.horizontal, GSpace.l + 4)
        .padding(.top, GSpace.m + 2)
        .padding(.bottom, GSpace.s + 2)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(GColor.hairline).frame(height: 1)
                }
                .ignoresSafeArea()
        }
    }

    /// Ступени качества плитками: размер и полоски живости, чтобы мёртвое
    /// 4K не выглядело равным живому Full HD.
    @ViewBuilder
    private var quality: some View {
        if let voice {
            HStack(spacing: 8) {
                ForEach(voice.tiers) { item in
                    let selected = item.tier == selectedTier?.tier
                    Button {
                        withAnimation(Motion.spring) { tier = item.tier }
                    } label: {
                        VStack(spacing: 3) {
                            Text(item.tier.label)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            HStack(spacing: 4) {
                                SignalBars(
                                    level: SourceHealth.level(seeders: item.peakSeeders, health: item.health),
                                    size: 9, tint: selected ? GColor.onPrimary : nil
                                )
                                Text(episodeSize(item.best))
                                    .font(.caption2.monospacedDigit())
                                    .lineLimit(1)
                            }
                            .opacity(0.85)
                        }
                        .foregroundStyle(selected ? GColor.onPrimary : GColor.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                                    .fill(GColor.primaryFill)
                                    .matchedGeometryEffect(id: "tier", in: tierPill)
                            } else {
                                RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                                    .fill(GColor.surface)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: GRadius.m, style: .continuous).strokeBorder(GColor.hairline)
                                    }
                            }
                        }
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    /// Размер того, что реально качается: у сезонного пака — на серию.
    private func episodeSize(_ candidate: TorrentCandidate) -> String {
        guard target != nil, let range = candidate.parsed.episodes, range.count > 1 else {
            return candidate.sizeLabel
        }
        return "≈" + Self.sizeLabel(candidate.sizeBytes / Int64(range.count))
    }

    static func sizeLabel(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 10 { return String(format: "%.0f ГБ", gb) }
        if gb >= 1 { return String(format: "%.1f ГБ", gb) }
        return String(format: "%.0f МБ", Double(bytes) / 1_000_000)
    }

    private var startButton: some View {
        Button {
            if let voice, let chosen = selectedTier { onStart(voice, chosen) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                    .font(.headline)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Смотреть")
                        .font(.headline)
                    if let voice, let chosen = selectedTier {
                        Text("\(voice.identity.label) · \(chosen.tier.label)")
                            .font(.caption.weight(.medium))
                            .opacity(0.8)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                if let chosen = selectedTier {
                    SignalBars(level: SourceHealth.level(chosen.best), size: 16, tint: GColor.onPrimary)
                }
            }
            .foregroundStyle(GColor.onPrimary)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                    .fill(GColor.primaryFill)
                    .opacity(selectedTier == nil ? 0.35 : 1)
            }
        }
        .buttonStyle(.pressable(scale: 0.97))
        .disabled(selectedTier == nil)
    }
}

/// Живость раздачи для интерфейса: уровень от 0 до 4, как полоски сети.
enum SourceHealth {
    static func level(_ candidate: TorrentCandidate) -> Int {
        level(seeders: candidate.seeders, health: candidate.health)
    }

    static func level(seeders: Int, health: TorrentCandidate.Health) -> Int {
        guard health != .unknown else { return 0 }
        switch seeders {
        case ..<5: return 1
        case 5..<20: return 2
        case 20..<80: return 3
        default: return 4
        }
    }

    static func label(_ candidate: TorrentCandidate) -> String {
        switch level(candidate) {
        case 4: "быстрый старт"
        case 3: "хорошая скорость"
        case 2: "средняя скорость"
        case 1: "мало сидов"
        default: "сиды неизвестны"
        }
    }

    static func color(level: Int) -> Color {
        switch level {
        case 3, 4: Palette.seed
        case 1, 2: Palette.warn
        default: Palette.tertiary
        }
    }
}

/// Полоски сигнала: сколько из четырёх горит.
struct SignalBars: View {
    let level: Int
    var size: CGFloat = 12
    /// Свой цвет — на акцентной плитке; иначе цвет живости.
    var tint: Color? = nil

    var body: some View {
        Image(systemName: "cellularbars", variableValue: Double(max(0, min(4, level))) / 4)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint ?? SourceHealth.color(level: level))
            .accessibilityLabel(level == 0 ? "Сиды неизвестны" : "Живость \(level) из 4")
    }
}
