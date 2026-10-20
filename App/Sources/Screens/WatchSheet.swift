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
        let voice = initial.flatMap { options.voice($0.voiceKey) } ?? options.voices.first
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
                        .font(.subheadline)
                        .foregroundStyle(Palette.warn)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.warn.opacity(0.1), in: .rect(cornerRadius: 14, style: .continuous))
                }
                voices
                releases
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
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
                CatalogImage(url: model.images.url(item.posterPath, .posterSmall))
                    .frame(width: 46, height: 69)
                    .clipShape(.rect(cornerRadius: 9, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("КАК СМОТРЕТЬ")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(Palette.accent)
                Text(title)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)
                if let target {
                    Text("Сезон \(target.season) · Серия \(target.episode)")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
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
                    Button(showsAllVoices ? "Свернуть" : "Все \(options.voices.count)") {
                        withAnimation(Motion.spring) { showsAllVoices.toggle() }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.accent)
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
                        .foregroundStyle(selected ? Palette.onAccent : Palette.secondary)
                        .frame(width: 26, height: 26)
                        .background {
                            if selected {
                                Circle().fill(Palette.accentGradient)
                            } else {
                                Circle().fill(Palette.raised)
                            }
                        }
                    if isBest {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Palette.accent)
                            .accessibilityLabel("Лучший выбор")
                    }
                    Spacer(minLength: 0)
                    SignalBars(level: peak.map { SourceHealth.level(seeders: $0.peakSeeders, health: $0.health) } ?? 0)
                }
                Text(item.identity.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.85)
                Text(voiceSubtitle(item))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Palette.surface)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Palette.accent.opacity(0.1))
                        }
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(Palette.line.opacity(0.5)),
                                  lineWidth: selected ? 1.5 : 1)
            }
            .shadow(color: Palette.accent.opacity(selected ? 0.22 : 0), radius: 12)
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
                        Button(showsAllReleases ? "Свернуть" : "Все \(all.count)") {
                            withAnimation(Motion.spring) { showsAllReleases.toggle() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.accent)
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
                            Divider().overlay(Palette.line.opacity(0.5)).padding(.leading, 50)
                        }
                    }
                }
                .background(Palette.surface, in: .rect(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Palette.line.opacity(0.5))
                }
                Text("Нажмите на раздачу, чтобы запустить именно её. Остальные откроются вместе с ней как запасные — если она застрянет, Grain перейдёт на живую.")
                    .font(.caption)
                    .foregroundStyle(Palette.tertiary)
            }
        }
    }

    private func releaseRow(_ candidate: TorrentCandidate, isDefault: Bool) -> some View {
        HStack(spacing: 12) {
            SignalBars(level: SourceHealth.level(candidate), size: 15)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(releaseTitle(candidate))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(releaseDetails(candidate))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isDefault {
                Text("ОСНОВНАЯ")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Palette.accent.opacity(0.14), in: .capsule)
            } else {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Palette.secondary.opacity(0.6))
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
                        Text("Выбрать").fontWeight(.semibold).foregroundStyle(Palette.accent)
                    }
                    .font(.footnote)
                    .foregroundStyle(Palette.warn)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Palette.warn.opacity(0.1), in: .capsule)
                }
                .buttonStyle(.pressable(scale: 0.98))
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            startButton
        }
        .animation(Motion.spring, value: tier)
        .animation(Motion.spring, value: voiceKey)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 0.5)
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
                                    size: 9, tint: selected ? Palette.onAccent : nil
                                )
                                Text(episodeSize(item.best))
                                    .font(.caption2.monospacedDigit())
                                    .lineLimit(1)
                            }
                            .opacity(0.85)
                        }
                        .foregroundStyle(selected ? Palette.onAccent : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Palette.accentGradient)
                                    .matchedGeometryEffect(id: "tier", in: tierPill)
                            } else {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Palette.surface)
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
                    SignalBars(level: SourceHealth.level(chosen.best), size: 16, tint: Palette.onAccent)
                }
            }
            .foregroundStyle(Palette.onAccent)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Palette.accentGradient)
                    .opacity(selectedTier == nil ? 0.35 : 1)
            }
            .shadow(color: Palette.accent.opacity(selectedTier == nil ? 0 : 0.35), radius: 14, y: 6)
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
