import SwiftUI
import GrainCore
import GrainRelease
import GrainMetadata

/// Лист «Как смотреть»: перевод, качество и раздача.
///
/// По умолчанию — одна строка: что приложение выбрало («Официальный
/// дубляж · Full HD») и кнопка «Смотреть». Девять зрителей из десяти
/// нажимают её и не читают остальное. Всё остальное — перевод, качество,
/// конкретная раздача — раскрывается по «Изменить». У каждого варианта
/// видна живость: полоски сигнала, как у сотовой сети.
struct WatchSheet: View {
    let title: String
    let item: MediaSummary?
    let options: WatchOptions
    let target: EpisodeTarget?
    /// Почему лист открылся сам, а не запуск сразу: например, запомненного
    /// перевода для этого сезона нет.
    var notice: String? = nil
    /// Лист сам задаёт свой размер: маленький, пока выбор свёрнут, и
    /// большой, когда раскрыт. Выключено, когда он вложен в другой лист.
    var sizesItself = false
    /// Кадр сверху вместо кадра сериала — например, кадр серии.
    var framePath: String? = nil
    /// Размеры — на серию, хотя конкретной серии нет: выбирают сразу для
    /// нескольких.
    var perEpisode = false
    /// Что делает главная кнопка: запускает или только выбирает.
    var actionTitle = String(localized: "Смотреть")
    var actionSymbol = "play.fill"
    /// Лист открыт из окна серии: стрелка возвращает туда.
    var onBack: (() -> Void)? = nil
    let onStart: (WatchOptions.Voice, WatchOptions.Tier) -> Void

    @Environment(AppModel.self) private var model
    @State private var voiceKey: String
    @State private var tier: QualityTier
    @State private var showsAllVoices = false
    @State private var showsAllReleases = false
    /// Раскрыты ли перевод, качество и раздачи.
    @State private var expanded: Bool
    @State private var detent: PresentationDetent
    /// Основной цвет кадра — для кнопки «Смотреть», как в карточке.
    @State private var filmColor: Color?
    /// Насколько прокручен лист: кадр сверху уезжает вместе с ним, а при
    /// оттягивании вниз растёт — пустой полосы над ним не бывает.
    @State private var scrollY: CGFloat = 0
    @Namespace private var tierPill
    @Namespace private var voicePill

    init(
        title: String,
        item: MediaSummary? = nil,
        options: WatchOptions,
        target: EpisodeTarget? = nil,
        notice: String? = nil,
        expanded: Bool = false,
        sizesItself: Bool = false,
        framePath: String? = nil,
        perEpisode: Bool = false,
        actionTitle: String = String(localized: "Смотреть"),
        actionSymbol: String = "play.fill",
        onBack: (() -> Void)? = nil,
        initial: ChoiceMemory.Choice?,
        onStart: @escaping (WatchOptions.Voice, WatchOptions.Tier) -> Void
    ) {
        self.title = title
        self.item = item
        self.options = options
        self.target = target
        self.notice = notice
        self.sizesItself = sizesItself
        self.framePath = framePath
        self.perEpisode = perEpisode
        self.actionTitle = actionTitle
        self.actionSymbol = actionSymbol
        self.onBack = onBack
        self.onStart = onStart
        // С предупреждением («прежнего перевода здесь нет») выбирать
        // придётся — лист сразу раскрыт.
        let open = expanded || notice != nil
        _expanded = State(initialValue: open)
        _detent = State(initialValue: open ? .large : Self.compact)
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

    private static let compact = PresentationDetent.height(420)

    /// Кадр сверху — когда лист открыт сам по себе. Вложенный в другой лист
    /// (под панелью навигации) он обходится строкой с названием.
    private var showsFrame: Bool { shownFrame != nil }
    private var shownFrame: String? { framePath ?? (sizesItself ? item?.backdropPath : nil) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if showsFrame {
                    frameHeader
                        .padding(.horizontal, -(GSpace.l + 4))
                        .padding(.top, -(GSpace.xl + 2))
                } else {
                    header
                }
                if let notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.gCallout)
                        .foregroundStyle(GColor.warning)
                        .padding(GSpace.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(GColor.warning.opacity(0.1), in: .rect(cornerRadius: GRadius.l, style: .continuous))
                }
                if expanded {
                    voices
                    qualitySection
                    releases
                } else {
                    summary
                }
            }
            .padding(.horizontal, GSpace.l + 4)
            .padding(.top, GSpace.xl + 2)
            .padding(.bottom, GSpace.xl)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(!expanded)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            scrollY = y
        }
        // Кадр — подложкой, а не частью списка: на всю ширину (полоса
        // прокрутки Mac не откусывает край) и тянется при оттягивании.
        .background(alignment: .top) {
            if showsFrame {
                SheetFrame(url: model.images.url(shownFrame, .backdropLarge), height: Self.frameHeight, scrollY: scrollY)
            }
        }
        .overlay(alignment: .topLeading) {
            if let onBack { SheetBackButton(action: onBack) }
        }
        .background(GColor.surface)
        .task(id: item?.id) {
            let url = model.images.url(item?.backdropPath, .backdropLarge)
            if let color = await FilmColor.of(url) { withAnimation(GMotion.cinematic) { filmColor = color } }
        }
        // Кнопка закреплена внизу: «Смотреть» под пальцем в любом состоянии.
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
        // Потянули лист вверх — это тоже «Изменить».
        .onChange(of: detent) { _, now in
            if now == .large, !expanded { withAnimation(Motion.spring) { expanded = true } }
        }
        .modifier(SelfSizing(enabled: sizesItself, expanded: expanded, detent: $detent, compact: Self.compact))
    }

    private func expand() {
        withAnimation(Motion.spring) {
            expanded = true
            detent = .large
        }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(spacing: 14) {
            if let item {
                GPosterArt(image: model.images.url(item.posterPath, .posterSmall))
                    .frame(width: 46, height: 69)
            }
            VStack(alignment: .leading, spacing: 3) {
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

    /// Кадр фильма во всю ширину листа, название — на нём. Лист начинается
    /// с того же кадра, что и карточка, а не с анкеты.
    private static var frameHeight: CGFloat { GPlatform.isMac ? 150 : 172 }

    /// Название поверх кадра; сам кадр — подложкой (`frameBackdrop`).
    private var frameHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(GColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let target {
                Text("Сезон \(target.season) · Серия \(target.episode)")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.frameHeight, alignment: .bottomLeading)
        .padding(.horizontal, GSpace.l + 4)
        .padding(.bottom, 2)
    }

    // MARK: - Свёрнутый вид

    /// Что выбрано — крупно и одной строкой подробностей.
    @ViewBuilder
    private var summary: some View {
        if let voice, let chosen = selectedTier {
            VStack(alignment: .leading, spacing: 6) {
                Text(voice.identity.displayLabel)
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 8) {
                    SignalBars(level: SourceHealth.level(seeders: chosen.peakSeeders, health: chosen.health), size: 13)
                    Text(summaryDetails(chosen))
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { expand() }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Изменить перевод и качество")
        }
    }

    /// «Full HD · HDR10 · 10 ГБ · быстрый старт»
    private func summaryDetails(_ chosen: WatchOptions.Tier) -> String {
        var parts = [chosen.tier.label]
        if let range = chosen.best.parsed.dynamicRange, range != .sdr { parts.append(range.label) }
        parts.append(episodeSize(chosen.best))
        parts.append(SourceHealth.label(seeders: chosen.peakSeeders, health: chosen.health))
        return parts.joined(separator: " · ")
    }

    // MARK: - Перевод

    private var voices: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                heading(String(localized: "Озвучка"))
                if options.voices.count > 6 {
                    GButton(showsAllVoices ? String(localized: "Свернуть") : String(localized: "Все \(options.voices.count)"), variant: .ghost, size: .small) {
                        withAnimation(Motion.spring) { showsAllVoices.toggle() }
                    }
                    .fixedSize()
                }
            }
            // Без линий и рамки: выбранный перевод отмечен плашкой, которая
            // переезжает за пальцем.
            VStack(spacing: 2) {
                ForEach(Array(visibleVoices.enumerated()), id: \.element.id) { index, item in
                    voiceRow(item, isBest: index == 0)
                }
            }
            .padding(.horizontal, -10)
        }
    }

    /// Заголовок раздела — словом, а не капслоком.
    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .tracking(-0.2)
            .foregroundStyle(GColor.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Перевод строкой: название, до какого качества и сколько сидов.
    private func voiceRow(_ item: WatchOptions.Voice, isBest: Bool) -> some View {
        let selected = item.identity.key == voiceKey
        let peak = item.tiers.max { $0.peakSeeders < $1.peakSeeders }
        return Button {
            withAnimation(Motion.spring) { voiceKey = item.identity.key }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(item.identity.displayLabel)
                            .font(.system(size: 16, weight: selected ? .semibold : .medium))
                            .foregroundStyle(GColor.textPrimary)
                            .lineLimit(1)
                        if isBest { GBadge(String(localized: "Лучший")).accessibilityLabel("Лучший выбор") }
                    }
                    Text(voiceSubtitle(item))
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                SignalBars(level: peak.map { SourceHealth.level(seeders: $0.peakSeeders, health: $0.health) } ?? 0, size: 14)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(minHeight: 52)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: GRadius.m + 2, style: .continuous)
                        .fill(GColor.raised)
                        .matchedGeometryEffect(id: "voice", in: voicePill)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// «до Full HD · 41 сид» — лучшее качество и самая живая раздача.
    private func voiceSubtitle(_ voice: WatchOptions.Voice) -> String {
        let best = voice.bestTier?.label ?? ""
        let peak = voice.tiers.map(\.peakSeeders).max() ?? 0
        guard peak > 0 else { return String(localized: "\(best) · сиды неизвестны") }
        return String(localized: "до \(best) · \(Plural.seeders(peak))")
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
                    heading(String(localized: "Раздачи \(chosen.tier.label)"))
                    if all.count > 3 {
                        GButton(showsAllReleases ? String(localized: "Свернуть") : String(localized: "Все \(all.count)"), variant: .ghost, size: .small) {
                            withAnimation(Motion.spring) { showsAllReleases.toggle() }
                        }
                        .fixedSize()
                    }
                }
                VStack(spacing: 6) {
                    ForEach(shown, id: \.infoHash) { candidate in
                        Button {
                            onStart(voice, chosen.starting(with: candidate))
                        } label: {
                            releaseRow(candidate, isDefault: candidate.infoHash == chosen.best.infoHash)
                                .background(GColor.raised, in: .rect(cornerRadius: GRadius.m + 2, style: .continuous))
                        }
                        .buttonStyle(.pressable(scale: 0.98))
                    }
                }
                Text("Нажмите, чтобы запустить именно эту. Остальные станут запасными.")
                    .font(.system(size: 13))
                    .foregroundStyle(GColor.textSecondary)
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
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isDefault {
                GBadge(String(localized: "Основная"))
            } else {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(GColor.surface, in: .circle)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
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
            size += String(localized: ", \(range.count) сер.")
        } else if candidate.parsed.seasons.count > 1 {
            size += String(localized: ", \(candidate.parsed.seasons.count) сез.")
        }
        let seeds = candidate.health == .unknown
            ? String(localized: "сиды неизвестны")
            : String(localized: "\(Plural.seeders(candidate.seeders)) · \(candidate.leechers) кач.")
        return [candidate.tracker.label, size, seeds].joined(separator: " · ")
    }

    // MARK: - Низ: качество и запуск

    private var dock: some View {
        VStack(spacing: 12) {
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
                }
                .buttonStyle(.pressable(scale: 0.98))
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            startButton
            if !expanded {
                Button { expand() } label: {
                    HStack(spacing: 5) {
                        Text("Изменить перевод или качество")
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable(scale: 0.98))
                .transition(.opacity)
            }
        }
        .animation(Motion.spring, value: tier)
        .animation(Motion.spring, value: voiceKey)
        .padding(.horizontal, GSpace.l + 4)
        .padding(.top, GSpace.m + 2)
        .padding(.bottom, GSpace.s + 2)
        // Плотный низ, растворяющийся вверх: список уходит под кнопку без
        // линии и стекла.
        .background {
            LinearGradient(
                stops: [.init(color: GColor.surface.opacity(0), location: 0), .init(color: GColor.surface, location: 0.28)],
                startPoint: .top, endPoint: .bottom
            )
            .padding(.top, -24)
            .ignoresSafeArea()
        }
    }

    private var qualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(String(localized: "Качество"))
            quality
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
                        VStack(spacing: 4) {
                            Text(item.tier.label)
                                .font(.system(size: 16, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            HStack(spacing: 4) {
                                SignalBars(
                                    level: SourceHealth.level(seeders: item.peakSeeders, health: item.health),
                                    size: 9, tint: selected ? GColor.onPrimary : nil
                                )
                                Text(episodeSize(item.best))
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .lineLimit(1)
                            }
                            .opacity(0.85)
                        }
                        .foregroundStyle(selected ? GColor.onPrimary : GColor.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                                    .fill(GColor.primaryFill)
                                    .matchedGeometryEffect(id: "tier", in: tierPill)
                            } else {
                                RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                                    .fill(GColor.raised)
                            }
                        }
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    private func episodeSize(_ candidate: TorrentCandidate) -> String {
        Self.episodeSize(candidate, isEpisode: target != nil || perEpisode)
    }

    /// Размер того, что реально качается: у пака — на одну серию.
    static func episodeSize(_ candidate: TorrentCandidate, isEpisode: Bool) -> String {
        guard isEpisode else { return candidate.sizeLabel }
        let seasons = candidate.parsed.seasons.count
        // Число серий в названии бывает не указано: тогда считаем по десять
        // на сезон — грубо, но не размер всего пака вместо серии.
        let count = candidate.parsed.episodes.map(\.count) ?? seasons * 10
        guard count > 1 else { return candidate.sizeLabel }
        return "≈" + Self.sizeLabel(candidate.sizeBytes / Int64(count))
    }

    nonisolated static func sizeLabel(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        let digits = gb >= 1 && gb < 10 ? 1 : 0
        let value = (gb >= 1 ? gb : Double(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(digits)).grouping(.never))
        return gb >= 1 ? String(localized: "\(value) ГБ") : String(localized: "\(value) МБ")
    }

    private var startButton: some View {
        Button {
            if let voice, let chosen = selectedTier { onStart(voice, chosen) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: actionSymbol)
                    .font(.system(size: 17, weight: .bold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(actionTitle)
                        .font(.system(size: 17, weight: .semibold))
                    if expanded, let voice, let chosen = selectedTier {
                        Text("\(voice.identity.displayLabel) · \(chosen.tier.label)")
                            .font(.caption.weight(.medium))
                            .opacity(0.8)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                }
                if expanded {
                    Spacer(minLength: 0)
                    if let chosen = selectedTier {
                        SignalBars(level: SourceHealth.level(chosen.best), size: 16, tint: Color(white: 0.07))
                    }
                }
            }
            .padding(.vertical, expanded ? 8 : 6)
            .frame(maxWidth: .infinity)
        }
        // Цвета фильма — как «Смотреть» в карточке.
        .buttonStyle(FilmButtonStyle(tint: filmColor, height: 56, isDimmed: selectedTier == nil))
        .disabled(selectedTier == nil)
    }
}

/// Кадр сверху листа: уезжает вверх вместе со списком, а при оттягивании
/// вниз растёт от нижнего края.
struct SheetFrame: View {
    let url: URL?
    let height: CGFloat
    let scrollY: CGFloat

    var body: some View {
        CatalogImage(url: url)
            .frame(height: height + max(0, -scrollY))
            .frame(maxWidth: .infinity)
            .clipped()
            // Зерно под градиентом: поверх него край кадра был бы виден швом.
            .overlay { FilmGrain(animated: false).opacity(0.25) }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.25), location: 0),
                        .init(color: .black.opacity(0.05), location: 0.35),
                        .init(color: GColor.surface.opacity(0.85), location: 0.82),
                        // Чуть раньше края: на дробной высоте последний ряд
                        // точек просвечивал тонкой линией.
                        .init(color: GColor.surface, location: 0.98),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .offset(y: -max(0, scrollY))
            .allowsHitTesting(false)
            .ignoresSafeArea(edges: .top)
    }
}

/// Стрелка «назад» на кадре листа.
struct SheetBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: GPlatform.isMac ? 32 : 40, height: GPlatform.isMac ? 32 : 40)
                .background(.black.opacity(0.5), in: .circle)
        }
        .buttonStyle(.pressable(scale: 0.9))
        .padding(14)
        .accessibilityLabel("Назад")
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
        label(seeders: candidate.seeders, health: candidate.health)
    }

    static func label(seeders: Int, health: TorrentCandidate.Health) -> String {
        switch level(seeders: seeders, health: health) {
        case 4: String(localized: "быстрый старт")
        case 3: String(localized: "хорошая скорость")
        case 2: String(localized: "средняя скорость")
        case 1: String(localized: "мало сидов")
        default: String(localized: "сиды неизвестны")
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

/// Размер листа: маленький, пока выбор свёрнут, большой — когда раскрыт.
private struct SelfSizing: ViewModifier {
    let enabled: Bool
    let expanded: Bool
    @Binding var detent: PresentationDetent
    let compact: PresentationDetent

    func body(content: Content) -> some View {
        if enabled {
            content
                .presentationDetents([compact, .large], selection: $detent)
                .presentationDragIndicator(.visible)
                .presentationBackground(GColor.surface)
                .closableSheet(width: 560, height: expanded ? 740 : 440)
        } else {
            content
        }
    }
}
