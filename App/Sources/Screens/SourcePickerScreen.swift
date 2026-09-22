import SwiftUI
import GrainCore
import GrainRelease
import GrainIndexers

/// Выбор источника: озвучка сверху, качество снизу.
///
/// Озвучка выбирается первой и залипает: группа — это фильтр, а не
/// разбиение, поэтому перебор качества внутри неё не может потерять
/// выбранный перевод. Если чего-то нет, экран говорит об этом прямо.
struct SourcePickerScreen: View {
    let query: String

    @Environment(AppModel.self) private var model
    @State private var phase = Phase.loading
    @State private var candidates: [TorrentCandidate] = []
    @State private var voice: VoiceKey?
    @State private var selectedHash: InfoHash?

    private enum Phase: Equatable {
        case loading
        case failed(String)
        case ready
    }

    private var selection: SourceSelection {
        SourceSelector().select(
            from: candidates,
            preferences: model.preferences,
            voice: voice,
            keeping: selectedHash
        )
    }

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView("Ищем раздачи…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("Поиск не удался", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Повторить") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                }
            case .ready:
                content
            }
        }
        .background(Palette.ground)
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: - Содержимое

    @ViewBuilder
    private var content: some View {
        let selection = self.selection
        if selection.isEmpty {
            ContentUnavailableView(
                emptyTitle(selection),
                systemImage: "magnifyingglass",
                description: Text(emptyDescription(selection))
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("\(candidates.count) раздач")
                        .font(.subheadline)
                        .foregroundStyle(Palette.tertiary)

                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Озвучка")
                        ForEach(selection.voiceOptions) { option in
                            VoiceRow(option: option, isSelected: option.key == selection.selectedVoice)
                                .onTapGesture {
                                    voice = option.key
                                    selectedHash = nil
                                }
                        }
                    }

                    if let notice = selection.notice {
                        NoticeBanner(notice: notice)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Качество · \(selection.selectedVoice?.label ?? "")")
                        ForEach(selection.qualityOptions) { candidate in
                            QualityRow(
                                candidate: candidate,
                                isSelected: candidate.infoHash == selection.selected?.infoHash
                            )
                            .onTapGesture { selectedHash = candidate.infoHash }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 96)
            }
            .safeAreaInset(edge: .bottom) {
                if let chosen = selection.selected {
                    NavigationLink(value: Route.preparation(chosen)) {
                        Label("Смотреть", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Palette.lamp, in: .rect(cornerRadius: 14))
                            .foregroundStyle(Palette.onLamp)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .background(.ultraThinMaterial)
                }
            }
        }
    }

    private func emptyTitle(_ selection: SourceSelection) -> String {
        if case .onlyScreenersHidden = selection.notice { return "Только экранки" }
        return "Ничего не найдено"
    }

    private func emptyDescription(_ selection: SourceSelection) -> String {
        if case .onlyScreenersHidden(let count) = selection.notice {
            return "Нашлось \(count) раздач, но все сняты с экрана кинотеатра. Их показ выключен в настройках."
        }
        return "Индексатор не знает раздач по запросу «\(query)»."
    }

    // MARK: - Загрузка

    private func load() async {
        phase = .loading
        do {
            candidates = try await model.indexer.search(IndexerQuery(title: query))
            phase = .ready
        } catch let error as IndexerError {
            phase = .failed(error.message)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

// MARK: - Строки

private struct VoiceRow: View {
    let option: SourceSelection.VoiceOption
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Palette.lamp)
                .opacity(isSelected ? 1 : 0)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(option.label)
                    .font(.subheadline.weight(.semibold))
                if !option.studios.isEmpty {
                    Text(option.studios.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(option.count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                if let best = option.bestResolution {
                    Text("до \(best.label)")
                        .font(.caption2)
                        .foregroundStyle(Palette.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isSelected ? Palette.raised : Palette.surface, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isSelected ? Palette.lamp : .clear, lineWidth: 1)
        }
        .contentShape(.rect)
    }
}

private struct QualityRow: View {
    let candidate: TorrentCandidate
    let isSelected: Bool

    private var parsed: ParsedRelease { candidate.parsed }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(resolutionText)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.lamp)
                Text(detailText)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(candidate.sizeLabel)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            HStack(spacing: 6) {
                HealthBadge(candidate: candidate)
                Text("·").foregroundStyle(Palette.tertiary)
                Text(trackerText)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
            }
            .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isSelected ? Palette.raised : Palette.surface, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isSelected ? Palette.lamp : .clear, lineWidth: 1)
        }
        .contentShape(.rect)
    }

    /// Выведенное разрешение помечается «≈», чтобы догадка не выглядела
    /// фактом.
    private var resolutionText: String {
        guard let resolution = parsed.resolution else { return "—" }
        return parsed.resolutionConfidence == .inferred ? "≈\(resolution.label)" : resolution.label
    }

    private var detailText: String {
        [parsed.dynamicRange.flatMap { $0 == .sdr ? nil : $0.label },
         parsed.source?.label,
         parsed.videoCodec?.label]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var trackerText: String {
        guard !candidate.mirrors.isEmpty else { return candidate.tracker.label }
        return "\(candidate.tracker.label) и ещё \(candidate.mirrors.count)"
    }
}

private struct HealthBadge: View {
    let candidate: TorrentCandidate

    var body: some View {
        HStack(spacing: 4) {
            Circle().frame(width: 6, height: 6)
            Text(text).monospacedDigit()
        }
        .foregroundStyle(color)
    }

    /// Нулевая статистика у индексатора означает «нет данных», а не
    /// «мертва», и так и подписывается.
    private var text: String {
        candidate.health == .unknown ? "нет данных" : "\(candidate.seeders)"
    }

    private var color: Color {
        switch candidate.health {
        case .unknown: Palette.tertiary
        case .weak: Palette.warn
        case .ok, .strong: Palette.seed
        }
    }
}

private struct NoticeBanner: View {
    let notice: SourceSelection.Notice

    var body: some View {
        if let text {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.raised, in: .rect(cornerRadius: 10))
                .overlay(alignment: .leading) {
                    Rectangle().fill(Palette.warn).frame(width: 2)
                        .clipShape(.rect(cornerRadius: 1))
                }
        }
    }

    private var text: String? {
        switch notice {
        case .betterResolutionElsewhere(let here, let voice, let there):
            "В этой озвучке максимум \(here.label). \(there.label) есть в варианте «\(voice.label)»."
        case .noPreferredVoice:
            "Русской озвучки не нашлось. Ниже — всё, что есть."
        case .onlyScreenersHidden, .empty:
            nil
        }
    }
}
