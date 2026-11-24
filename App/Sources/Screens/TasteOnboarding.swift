import SwiftUI

/// Знакомство: два экрана при первом запуске и для нового зрителя.
///
/// Первый — какие жанры нравятся: из них, пока своей истории нет,
/// строятся рекомендации. Второй — как смотреть кино: выбранный перевод
/// автовыбор будет ставить первым. Оба можно пропустить — приложение
/// научится и так, просто чуть позже.
struct TasteOnboarding: View {
    @Environment(AppModel.self) private var model
    @State private var step = 0
    @State private var genres: Set<String> = []
    @State private var voice: VoiceOption?

    enum VoiceOption: String, CaseIterable, Identifiable {
        case dubbing, voiceOver, original, any

        var id: String { rawValue }

        var title: String {
            switch self {
            case .dubbing: "Официальный дубляж"
            case .voiceOver: "Закадровый перевод"
            case .original: "В оригинале"
            case .any: "Неважно"
            }
        }

        var subtitle: String {
            switch self {
            case .dubbing: "Как в кинотеатре — голоса полностью заменены"
            case .voiceOver: "LostFilm, HDrezka и другие студии поверх оригинала"
            case .original: "Родная дорожка, при желании — с субтитрами"
            case .any: "Grain выберет сам по тому, что живее"
            }
        }

        var symbol: String {
            switch self {
            case .dubbing: "mic.fill"
            case .voiceOver: "person.3.fill"
            case .original: "globe"
            case .any: "sparkles"
            }
        }

        /// Ключ перевода во вкусе зрителя.
        var voiceKey: String? {
            switch self {
            case .dubbing: "type:dubbing:ru"
            case .voiceOver: "type:multi:ru"
            case .original: "type:original:en"
            case .any: nil
            }
        }
    }

    var body: some View {
        ZStack {
            GColor.ground.ignoresSafeArea()
            FilmGrain(animated: false).opacity(0.35).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                progress
                    .padding(.bottom, GSpace.xl)
                Group {
                    if step == 0 { genreStep } else { voiceStep }
                }
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(x: 24)),
                    removal: .opacity.combined(with: .offset(x: -24))
                ))
                Spacer(minLength: GSpace.l)
                buttons
            }
            .padding(.horizontal, GPlatform.isMac ? 56 : GSpace.gutter + 4)
            .padding(.vertical, GPlatform.isMac ? 48 : GSpace.xl)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .animation(.smooth(duration: 0.4), value: step)
        .preferredColorScheme(.dark)
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(0..<2) { index in
                Capsule()
                    .fill(.white.opacity(index <= step ? 0.9 : 0.15))
                    .frame(width: index == step ? 28 : 14, height: 5)
            }
        }
    }

    // MARK: - Жанры

    private var genreStep: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            header("Что вы любите смотреть?", "Отметьте несколько жанров — с них начнутся рекомендации.")
            FlowLayout(spacing: GSpace.s) {
                ForEach(GenreChoice.all) { genre in
                    let on = genres.contains(genre.id)
                    Button {
                        withAnimation(GMotion.snappy) {
                            if on { genres.remove(genre.id) } else { genres.insert(genre.id) }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: genre.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(on ? GColor.onPrimary : genre.tint)
                            Text(genre.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(on ? GColor.onPrimary : GColor.textPrimary)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 42)
                        .background(on ? GColor.primaryFill : .white.opacity(0.06), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(on ? 0 : 0.12)) }
                    }
                    .buttonStyle(.pressable(scale: 0.96))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - Озвучка

    private var voiceStep: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            header("Как вы смотрите кино?", "Этот перевод Grain будет предлагать первым. Поменять можно у любого фильма.")
            VStack(spacing: GSpace.s) {
                ForEach(VoiceOption.allCases) { option in
                    let on = voice == option
                    Button {
                        withAnimation(GMotion.snappy) { voice = option }
                    } label: {
                        HStack(spacing: GSpace.m) {
                            Image(systemName: option.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(on ? GColor.onPrimary : GColor.textSecondary)
                                .frame(width: 36, height: 36)
                                .background(on ? GColor.primaryFill : .white.opacity(0.08), in: .circle)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(GColor.textPrimary)
                                Text(option.subtitle)
                                    .font(.system(size: 13))
                                    .foregroundStyle(GColor.textSecondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(GColor.textPrimary)
                                .opacity(on ? 1 : 0)
                        }
                        .padding(GSpace.m)
                        .background(.white.opacity(on ? 0.1 : 0.04), in: .rect(cornerRadius: GRadius.l, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                                .strokeBorder(.white.opacity(on ? 0.35 : 0.1))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable(scale: 0.98))
                }
            }
        }
    }

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            Text(title)
                .font(.system(size: GPlatform.isMac ? 40 : 32, weight: .semibold))
                .tracking(-0.8)
                .foregroundStyle(GColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(.system(size: 15))
                .foregroundStyle(GColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Кнопки

    private var buttons: some View {
        HStack(spacing: GSpace.m) {
            Button("Пропустить") { finish(skipping: true) }
                .buttonStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(GColor.textSecondary)
            Spacer()
            GButton(step == 0 ? "Дальше" : "Готово", variant: .primary, size: .large) {
                if step == 0 { step = 1 } else { finish(skipping: false) }
            }
        }
    }

    private func finish(skipping: Bool) {
        let ids = skipping ? [] : GenreChoice.all
            .filter { genres.contains($0.id) }
            .flatMap { [$0.movieID, $0.showID].compactMap { $0 } }
        model.finishOnboarding(genres: Array(Set(ids)), voiceKey: skipping ? nil : voice?.voiceKey)
    }
}

extension View {
    /// Знакомство поверх всего — пока зритель новый.
    func tasteOnboarding(model: AppModel) -> some View {
        modifier(TasteOnboardingPresenter(model: model))
    }
}

private struct TasteOnboardingPresenter: ViewModifier {
    let model: AppModel
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .onChange(of: model.activeProfile, initial: true) { refresh() }
            .onChange(of: model.onboardingRevision) { refresh() }
            #if os(iOS)
            .fullScreenCover(isPresented: $shown) { TasteOnboarding().environment(model) }
            #else
            .sheet(isPresented: $shown) {
                TasteOnboarding()
                    .environment(model)
                    .frame(width: 760, height: 620)
                    .interactiveDismissDisabled()
            }
            #endif
    }

    private func refresh() {
        let needs = model.needsOnboarding
        if needs != shown { shown = needs }
    }
}
