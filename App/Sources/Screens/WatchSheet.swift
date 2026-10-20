import SwiftUI
import GrainCore
import GrainRelease
import GrainMetadata

/// Лист «Как смотреть»: перевод и качество.
///
/// Перевод называется студией или автором, а если их в раздачах нет —
/// человеческим названием. Качество — ступенями: какую из двадцати раздач
/// нужного разрешения взять, решает ранжирование, а не зритель.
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
    @State private var showsDetails = false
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

    /// Пять пунктов видно сразу, остальное — по «Ещё».
    private var visibleVoices: [WatchOptions.Voice] {
        var list = showsAllVoices ? options.voices : Array(options.voices.prefix(5))
        if let voice, !list.contains(voice) { list.append(voice) }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(Palette.warn)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.warn.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
                }
                voices
                details
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        // Качество и кнопка закреплены внизу: в половинной высоте листа
        // должны быть видны сразу и перевод, и качество, и «Смотреть».
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 14) {
                quality
                startButton
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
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
        .sensoryFeedback(.selection, trigger: voiceKey)
        .sensoryFeedback(.selection, trigger: tier)
        .onChange(of: voiceKey) {
            // Сохраняем ступень, если она есть и в новой озвучке.
            if voice?.tier(tier) == nil {
                withAnimation(Motion.spring) { tier = voice?.recommendedTier ?? tier }
            }
        }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(spacing: 14) {
            if let item {
                CatalogImage(url: model.images.url(item.posterPath, .posterSmall))
                    .frame(width: 52, height: 78)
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
        }
    }

    // MARK: - Перевод

    private var voices: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Озвучка")
            ForEach(Array(visibleVoices.enumerated()), id: \.element.id) { index, item in
                let selected = item.identity.key == voiceKey
                Button {
                    withAnimation(Motion.spring) { voiceKey = item.identity.key }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: Self.icon(item.identity.group))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(selected ? Palette.onAccent : Palette.secondary)
                            .frame(width: 38, height: 38)
                            .background {
                                if selected {
                                    Circle().fill(Palette.accentGradient)
                                } else {
                                    Circle().fill(Palette.raised)
                                }
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.identity.label)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if index == 0 {
                                    Text("ЛУЧШИЙ ВЫБОР")
                                        .font(.system(size: 9, weight: .heavy))
                                        .tracking(0.6)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(Palette.accent.opacity(0.18), in: .capsule)
                                        .foregroundStyle(Palette.accent)
                                }
                            }
                            Text(voiceSubtitle(item))
                                .font(.caption)
                                .foregroundStyle(Palette.tertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selected ? Palette.accent : Palette.line)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .padding(12)
                    .background(Palette.surface, in: .rect(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(selected ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(Palette.line.opacity(0.6)),
                                          lineWidth: selected ? 1.5 : 1)
                    }
                    .shadow(color: Palette.accent.opacity(selected ? 0.25 : 0), radius: 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable(scale: 0.98))
            }
            if options.voices.count > 5 {
                Button(showsAllVoices ? "Свернуть" : "Ещё \(options.voices.count - 5)") {
                    withAnimation(Motion.spring) { showsAllVoices.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .padding(.top, 2)
            }
        }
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

    // MARK: - Качество

    /// Ступени качества плитками: под названием — размер файла, чтобы было
    /// видно, во что обойдётся 4K.
    @ViewBuilder
    private var quality: some View {
        if let voice {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(voice.tiers) { item in
                        let selected = item.tier == selectedTier?.tier
                        Button {
                            withAnimation(Motion.spring) { tier = item.tier }
                        } label: {
                            VStack(spacing: 2) {
                                Text(item.tier.label)
                                    .font(.subheadline.weight(.bold))
                                HStack(spacing: 4) {
                                    // Живость ступени видна до выбора: мёртвое
                                    // 4K не должно выглядеть равным живому Full HD.
                                    Circle()
                                        .fill(selected ? Palette.onAccent.opacity(0.85) : healthColor(item.health))
                                        .frame(width: 5, height: 5)
                                    Text(item.best.sizeLabel)
                                        .font(.caption2.monospacedDigit())
                                }
                                .opacity(0.8)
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

                if let chosen = selectedTier {
                    HStack(spacing: 8) {
                        Circle().fill(healthColor(chosen.health)).frame(width: 7, height: 7)
                            .shadow(color: healthColor(chosen.health), radius: 3)
                        Text(summary(chosen))
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                            .contentTransition(.opacity)
                    }
                    // В выбранном качестве почти никто не раздаёт, а рядом
                    // есть живое — говорим об этом до нажатия, а не после
                    // двух минут на экране подготовки.
                    if let livelier = voice.livelierTier(than: chosen) {
                        Button {
                            withAnimation(Motion.spring) { tier = livelier.tier }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                Text("Мало сидов — может грузиться долго. В \(livelier.tier.label) их \(livelier.peakSeeders)")
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Text("Выбрать").fontWeight(.semibold).foregroundStyle(Palette.accent)
                            }
                            .font(.footnote)
                            .foregroundStyle(Palette.warn)
                            .padding(10)
                            .background(Palette.warn.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.pressable(scale: 0.98))
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
            }
        }
    }

    /// Технические подробности — для тех, кому важно, какая именно раздача.
    @ViewBuilder
    private var details: some View {
        if let chosen = selectedTier {
            DisclosureGroup(isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Нажмите на раздачу, чтобы запустить именно её. Остальные откроются вместе с ней как запасные.")
                        .font(.caption)
                        .foregroundStyle(Palette.tertiary)
                    ForEach(chosen.all.prefix(8), id: \.infoHash) { candidate in
                        Button {
                            if let voice { onStart(voice, chosen.starting(with: candidate)) }
                        } label: {
                            releaseRow(candidate, isDefault: candidate.infoHash == chosen.best.infoHash)
                        }
                        .buttonStyle(.pressable(scale: 0.98))
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("Подробнее о раздаче")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            .tint(Palette.secondary)
        }
    }

    private var startButton: some View {
        Button {
            if let voice, let chosen = selectedTier { onStart(voice, chosen) }
        } label: {
            AccentButtonLabel(title: "Смотреть", isDimmed: selectedTier == nil)
        }
        .buttonStyle(.pressable(scale: 0.97))
        .disabled(selectedTier == nil)
    }

    private func releaseRow(_ candidate: TorrentCandidate, isDefault: Bool) -> some View {
        HStack(spacing: 10) {
            Circle().fill(healthColor(candidate.health)).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text([candidate.parsed.resolution?.label, candidate.parsed.source?.label,
                      candidate.parsed.videoCodec?.label, candidate.sizeLabel]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Text([candidate.tracker.label, seedsLabel(candidate)].joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Palette.tertiary)
            }
            Spacer(minLength: 6)
            if isDefault {
                Text("ПО УМОЛЧАНИЮ")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(Palette.accent)
            } else {
                Image(systemName: "play.circle")
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Palette.surface, in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect)
    }

    private func seedsLabel(_ candidate: TorrentCandidate) -> String {
        guard candidate.health != .unknown else { return "сиды: нет данных" }
        return "\(candidate.seeders) сид. · \(candidate.leechers) кач."
    }

    /// «Full HD · HD · до 230 сидов» — живость перевода видна в списке.
    private func voiceSubtitle(_ voice: WatchOptions.Voice) -> String {
        let tiers = voice.tiers.map(\.tier.label).joined(separator: " · ")
        let peak = voice.tiers.map(\.peakSeeders).max() ?? 0
        return peak > 0 ? "\(tiers) · до \(peak) сидов" : tiers
    }

    private func summary(_ tier: WatchOptions.Tier) -> String {
        let candidate = tier.best
        var parts = [candidate.sizeLabel]
        if let range = candidate.parsed.dynamicRange, range != .sdr { parts.append(range.label) }
        if tier.health == .unknown {
            parts.append("сиды: нет данных")
        } else {
            parts.append("\(candidate.seeders) сидов")
            if tier.alternatives.count > 0 {
                parts.append("ещё \(tier.alternatives.count) запасн.")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func healthColor(_ health: TorrentCandidate.Health) -> Color {
        switch health {
        case .unknown: Palette.tertiary
        case .weak: Palette.warn
        case .ok, .strong: Palette.seed
        }
    }
}
