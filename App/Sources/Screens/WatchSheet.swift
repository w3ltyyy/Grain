import SwiftUI
import GrainCore
import GrainRelease

/// Лист «Как смотреть»: перевод и качество.
///
/// Перевод называется студией или автором, а если их в раздачах нет —
/// человеческим названием. Качество — ступенями: какую из двадцати раздач
/// нужного разрешения взять, решает ранжирование, а не зритель.
struct WatchSheet: View {
    let title: String
    let options: WatchOptions
    let onStart: (WatchOptions.Voice, WatchOptions.Tier) -> Void

    @State private var voiceKey: String
    @State private var tier: QualityTier
    @State private var showsAllVoices = false
    @State private var showsDetails = false

    init(
        title: String,
        options: WatchOptions,
        initial: ChoiceMemory.Choice?,
        onStart: @escaping (WatchOptions.Voice, WatchOptions.Tier) -> Void
    ) {
        self.title = title
        self.options = options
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
                Text("Как смотреть «\(title)»")
                    .font(.title3.weight(.bold))
                    .padding(.top, 24)

                voices
                details
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        // Качество и кнопка закреплены внизу: в половинной высоте листа
        // должны быть видны сразу и перевод, и качество, и «Смотреть».
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 14) {
                quality
                startButton
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .background(.ultraThinMaterial)
        }
        .background(Palette.ground)
        .onChange(of: voiceKey) {
            // Сохраняем ступень, если она есть и в новой озвучке.
            if voice?.tier(tier) == nil { tier = voice?.recommendedTier ?? tier }
        }
    }

    // MARK: - Перевод

    private var voices: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Озвучка")
            ForEach(visibleVoices) { item in
                Button { voiceKey = item.identity.key } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.identity.key == voiceKey ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(item.identity.key == voiceKey ? Palette.accent : Palette.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.identity.label)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(item.tiers.map(\.tier.label).joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(Palette.tertiary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                    .background(
                        item.identity.key == voiceKey ? Palette.raised : Palette.surface,
                        in: .rect(cornerRadius: 12)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if options.voices.count > 5 {
                Button(showsAllVoices ? "Свернуть" : "Ещё \(options.voices.count - 5)") {
                    withAnimation(.snappy) { showsAllVoices.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Качество

    @ViewBuilder
    private var quality: some View {
        if let voice {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Качество", selection: $tier) {
                    ForEach(voice.tiers) { item in
                        Text(item.tier.label).tag(item.tier)
                    }
                }
                .pickerStyle(.segmented)

                if let chosen = selectedTier {
                    HStack(spacing: 8) {
                        Circle().fill(healthColor(chosen.best)).frame(width: 7, height: 7)
                        Text(summary(chosen.best))
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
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
                    ForEach([chosen.best] + chosen.alternatives.prefix(6), id: \.infoHash) { candidate in
                        VStack(alignment: .leading, spacing: 2) {
                            Text([candidate.parsed.resolution?.label, candidate.parsed.source?.label,
                                  candidate.parsed.videoCodec?.label, candidate.sizeLabel]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote.weight(.semibold))
                            Text("\(candidate.tracker.label) · \(candidate.seeders) сидов")
                                .font(.caption)
                                .foregroundStyle(Palette.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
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
            Label("Смотреть", systemImage: "play.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Palette.accent, in: .rect(cornerRadius: 14))
                .foregroundStyle(Palette.onAccent)
        }
        .disabled(selectedTier == nil)
    }

    private func summary(_ candidate: TorrentCandidate) -> String {
        var parts = [candidate.sizeLabel]
        if let range = candidate.parsed.dynamicRange, range != .sdr { parts.append(range.label) }
        parts.append(candidate.health == .unknown ? "сидов: нет данных" : "\(candidate.seeders) сидов")
        return parts.joined(separator: " · ")
    }

    private func healthColor(_ candidate: TorrentCandidate) -> Color {
        switch candidate.health {
        case .unknown: Palette.tertiary
        case .weak: Palette.warn
        case .ok, .strong: Palette.seed
        }
    }
}
