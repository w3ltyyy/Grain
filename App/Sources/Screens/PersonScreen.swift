import SwiftUI
import GrainMetadata

/// Актёр или режиссёр: фото, биография и фильмография.
struct PersonScreen: View {
    let personID: Int

    @Environment(AppModel.self) private var model
    @State private var person: PersonDetails?
    @State private var error: String?
    @State private var expanded = false
    @State private var scope: Scope = .all
    @State private var drift = false

    enum Scope: CaseIterable, Hashable {
        case all, movies, shows

        var title: String {
            switch self {
            case .all: String(localized: "Всё")
            case .movies: String(localized: "Фильмы")
            case .shows: String(localized: "Сериалы")
            }
        }
    }

    var body: some View {
        ScrollView {
            if let person {
                content(person)
            } else if let error {
                GEmptyState(String(localized: "Не загрузилось"), symbol: "person.crop.circle.badge.exclamationmark", message: error, art: .offline,
                            actionTitle: String(localized: "Повторить")) { Task { await load() } }
                    .padding(.top, 120)
            } else {
                skeleton
            }
        }
        .scrollIndicators(.hidden)
        .debugScrollable()
        .background(GColor.ground)
        .ignoresSafeArea(edges: .top)
        .inlineNavigationTitle()
        .clearNavigationBar()
        .task { await load() }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            SkeletonBlock(cornerRadius: 0).frame(height: 360)
            HStack(spacing: GSpace.l) {
                SkeletonBlock(cornerRadius: GRadius.card).frame(width: 110, height: 165)
                VStack(alignment: .leading, spacing: GSpace.s) {
                    SkeletonBlock(cornerRadius: 6).frame(width: 200, height: 26)
                    SkeletonBlock(cornerRadius: 4).frame(width: 140, height: 12)
                }
            }
            .padding(.horizontal, GSpace.gutter)
        }
    }

    // MARK: - Шапка

    /// Кадр из самого известного фильма человека: страница — про его кино.
    private func hero(_ person: PersonDetails) -> some View {
        let lead = person.knownFor.first { $0.backdropPath != nil }
        return ZStack(alignment: .bottomLeading) {
            RemoteImage(url: model.images.url(lead?.backdropPath, .backdropLarge))
                .scaleEffect(drift ? 1.08 : 1, anchor: .center)
                .frame(height: GPlatform.isMac ? 460 : 420)
                .frame(maxWidth: .infinity)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.5), location: 0),
                            .init(color: .clear, location: 0.25),
                            .init(color: GColor.ground.opacity(0.7), location: 0.7),
                            .init(color: GColor.ground, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .clipped()
                .looping($drift, .easeInOut(duration: 22).repeatForever(autoreverses: true))
            HStack(alignment: .bottom, spacing: GSpace.l + 2) {
                RemoteImage(url: model.images.url(person.profilePath, .profile))
                    .overlay {
                        if person.profilePath == nil {
                            Image(systemName: "person.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(GColor.textTertiary)
                        }
                    }
                    .frame(width: GPlatform.isMac ? 140 : 108, height: GPlatform.isMac ? 210 : 162)
                    .clipShape(.rect(cornerRadius: GRadius.l, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(.white.opacity(0.15))
                    }
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                VStack(alignment: .leading, spacing: GSpace.s) {
                    if let department = person.department {
                        Text(Self.department(department)).gEyebrowStyle(.white.opacity(0.7))
                    }
                    Text(person.name)
                        .font(.system(size: GPlatform.isMac ? 44 : 30, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if !facts(person).isEmpty {
                        Text(facts(person))
                            .font(.gCallout)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(2)
                    }
                }
                .padding(.bottom, GSpace.xs)
            }
            .padding(.horizontal, GPlatform.isMac ? 48 : GSpace.gutter)
            .environment(\.colorScheme, .dark)
            .appear()
        }
    }

    // MARK: - Содержимое

    private func content(_ person: PersonDetails) -> some View {
        VStack(alignment: .leading, spacing: GSpace.section) {
            hero(person)

            if !person.biography.isEmpty {
                VStack(alignment: .leading, spacing: GSpace.s) {
                    Text("Биография").gEyebrowStyle()
                    Text(person.biography)
                        .font(.gBody)
                        .foregroundStyle(GColor.textSecondary)
                        .lineSpacing(3)
                        .lineLimit(expanded ? nil : 5)
                        .fixedSize(horizontal: false, vertical: true)
                    if person.biography.count > 280 {
                        GButton(expanded ? String(localized: "Свернуть") : String(localized: "Читать дальше"), variant: .ghost, size: .small) {
                            withAnimation(Motion.spring) { expanded.toggle() }
                        }
                        .padding(.leading, -GSpace.s)
                    }
                }
                .frame(maxWidth: ReadableWidth.column, alignment: .leading)
                .padding(.horizontal, GSpace.gutter)
                .appear(delay: 0.06)
            }

            let famous = Array(person.knownFor.prefix(10))
            if famous.count > 3 {
                GShelf(String(localized: "Самое известное")) {
                    ForEach(Array(famous.enumerated()), id: \.element.id) { index, item in
                        NavigationLink(value: Route.title(item)) {
                            GRankCard(rank: index + 1, image: model.images.url(item.posterPath, .poster), title: item.title,
                                      subtitle: MediaLabel.meta(item), rating: item.voteAverage,
                                      width: GPlatform.isMac ? GSize.poster : GSize.posterSmall + 6)
                        }
                        .buttonStyle(.pressable)
                        .shelfTransition()
                    }
                }
                .appear(delay: 0.1)
            }

            if !person.knownFor.isEmpty {
                filmography(person)
                    .appear(delay: 0.14)
            }
        }
        .padding(.bottom, GSpace.xxxl)
    }

    private func filmography(_ person: PersonDetails) -> some View {
        let items = person.knownFor.filter {
            switch scope {
            case .all: true
            case .movies: $0.kind == .movie
            case .shows: $0.kind == .tv
            }
        }
        return VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "Фильмография"), subtitle: "\(items.count) " + Plural.form(items.count, "работа", "работы", "работ"))
            if person.knownFor.contains(where: { $0.kind == .tv }) && person.knownFor.contains(where: { $0.kind == .movie }) {
                GSegmented(Scope.allCases, selection: $scope) { $0.title }
            }
            LazyVGrid(columns: PosterGrid.columns, spacing: GSpace.xl) {
                ForEach(items.prefix(80)) { item in
                    NavigationLink(value: Route.title(item)) {
                        GridPoster(item: item, images: model.images)
                    }
                    .buttonStyle(.pressable)
                    .scrollDepth()
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(GMotion.spring, value: scope)
        }
        .padding(.horizontal, GSpace.gutter)
    }

    private func facts(_ person: PersonDetails) -> String {
        var parts: [String] = []
        if let age = person.age {
            parts.append("\(age) " + Plural.form(age, "год", "года", "лет"))
        }
        if let place = person.placeOfBirth, !place.isEmpty { parts.append(place) }
        return parts.joined(separator: " · ")
    }

    private static func department(_ value: String) -> String {
        switch value {
        case "Acting": String(localized: "Актёр")
        case "Directing": String(localized: "Режиссёр")
        case "Writing": String(localized: "Сценарист")
        case "Production": String(localized: "Продюсер")
        default: value
        }
    }

    private func load() async {
        do {
            let loaded = try await model.catalog.person(id: personID)
            withAnimation(Motion.spring) { person = loaded }
        } catch let failure as TMDBClient.TMDBError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}
