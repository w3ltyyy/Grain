import SwiftUI

/// Знакомство: два экрана при первом запуске и для нового зрителя.
///
/// Первый — какие жанры нравятся: из них, пока своей истории нет,
/// строятся рекомендации. Второй — какой перевод автовыбор ставит первым.
/// Оба можно пропустить — приложение научится и так, просто чуть позже.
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
            case .dubbing: String(localized: "Официальный дубляж")
            case .voiceOver: String(localized: "Закадровый перевод")
            case .original: String(localized: "Оригинал")
            case .any: String(localized: "Любой")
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

    /// Перевод спрашивается только у русскоязычных: остальным выбирать
    /// между дубляжом и закадровым не из чего.
    private var stepCount: Int { AppLanguage.isRussian ? 2 : 1 }

    var body: some View {
        ZStack(alignment: .bottom) {
            GColor.ground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: GPlatform.isMac ? GSpace.xxl : GSpace.xl) {
                    Group {
                        if step == 0 { genreStep } else { voiceStep }
                    }
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 30)),
                        removal: .opacity.combined(with: .offset(x: -30))
                    ))
                }
                .padding(.horizontal, GSpace.gutter + 4)
                .padding(.top, GPlatform.isMac ? 84 : 40)
                .padding(.bottom, 150)
                .frame(maxWidth: step == 0 ? 980 : 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            dock
        }
        .animation(GMotion.cinematic, value: step)
        .sensoryFeedback(.selection, trigger: genres)
        .sensoryFeedback(.selection, trigger: voice)
        .environment(\.colorScheme, .dark)
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: GPlatform.isMac ? 46 : 36, weight: .bold))
            .tracking(-1)
            .foregroundStyle(GColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Жанры

    private var genreStep: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            header("Что вы любите смотреть?")
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: GSpace.m), count: GPlatform.isMac ? 4 : 2),
                spacing: GSpace.m
            ) {
                ForEach(GenreChoice.all.filter { !model.isChild || !$0.isGrim }) { genre in
                    let on = genres.contains(genre.id)
                    Button {
                        if on { genres.remove(genre.id) } else { genres.insert(genre.id) }
                    } label: {
                        CategoryTile(title: genre.name, symbol: genre.symbol, tint: genre.tint,
                                     artKey: "genre-\(genre.id)-all", isSelected: on, fill: true) {
                            guard let (media, id) = genre.id(for: .all) else { return [] }
                            return try await model.catalog.discover(kind: media, genre: id)
                        }
                        .opacity(genres.isEmpty || on ? 1 : 0.55)
                        .animation(GMotion.fade, value: genres)
                    }
                    .buttonStyle(.pressable(scale: 0.96))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - Озвучка

    private var voiceStep: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            header("Какой перевод предлагать первым?")
            VStack(spacing: GSpace.m) {
                ForEach(VoiceOption.allCases) { option in
                    let on = voice == option
                    Button {
                        withAnimation(GMotion.snappy) { voice = option }
                    } label: {
                        HStack(spacing: GSpace.l) {
                            Image(systemName: option.symbol)
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 48, height: 48)
                                .background((on ? GColor.onPrimary : GColor.textPrimary).opacity(0.12), in: .circle)
                            Text(option.title)
                                .font(.system(size: 18, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark")
                                .font(.system(size: 17, weight: .bold))
                                .opacity(on ? 1 : 0)
                        }
                        .foregroundStyle(on ? GColor.onPrimary : GColor.textPrimary)
                        .padding(GSpace.l)
                        .background(on ? GColor.primaryFill : GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable(scale: 0.98))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - Кнопки

    private var dock: some View {
        VStack(spacing: GSpace.s) {
            GButton(step + 1 < stepCount ? String(localized: "Далее") : String(localized: "Готово"), variant: .primary, size: .large, fullWidth: true) {
                if step + 1 < stepCount { step += 1 } else { finish(skipping: false) }
            }
            GButton(String(localized: "Пропустить"), variant: .ghost, size: .medium) { finish(skipping: true) }
        }
        .frame(maxWidth: GPlatform.isMac ? 360 : .infinity)
        .padding(.horizontal, GSpace.gutter + 4)
        .padding(.top, 40)
        .padding(.bottom, GPlatform.isMac ? GSpace.xl : GSpace.s)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                stops: [.init(color: GColor.ground.opacity(0), location: 0), .init(color: GColor.ground, location: 0.4)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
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
            // На Mac — во всё окно: лист с жанрами выглядел анкетой.
            .overlay {
                if shown {
                    TasteOnboarding()
                        .environment(model)
                        .transition(.opacity)
                        .onAppear { model.openPanels += 1 }
                        .onDisappear { model.openPanels -= 1 }
                }
            }
            .animation(GMotion.cinematic, value: shown)
            #endif
    }

    private func refresh() {
        let needs = model.needsOnboarding
        if needs != shown { shown = needs }
    }
}
