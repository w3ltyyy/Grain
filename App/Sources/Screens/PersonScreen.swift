import SwiftUI
import GrainMetadata

/// Актёр или режиссёр: фото, биография и фильмография.
struct PersonScreen: View {
    let personID: Int

    @Environment(AppModel.self) private var model
    @State private var person: PersonDetails?
    @State private var error: String?
    @State private var expanded = false

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            if let person {
                content(person)
            } else if let error {
                ContentUnavailableView("Не загрузилось", systemImage: "person.crop.circle.badge.exclamationmark",
                                       description: Text(error))
                    .padding(.top, 120)
            } else {
                VStack(spacing: 16) {
                    SkeletonBlock(cornerRadius: 80).frame(width: 150, height: 150)
                    SkeletonBlock(cornerRadius: 8).frame(width: 200, height: 26)
                }
                .padding(.top, 120)
                .frame(maxWidth: .infinity)
            }
        }
        .scrollIndicators(.hidden)
        .background(alignment: .top) { backdrop }
        .background(Palette.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
    }

    /// Размытое фото фоном — страница окрашена в человека.
    @ViewBuilder
    private var backdrop: some View {
        if let path = person?.profilePath {
            CatalogImage(url: model.images.url(path, .profile))
                .frame(height: 420)
                .blur(radius: 50)
                .opacity(0.45)
                .overlay { LinearGradient(colors: [.clear, Palette.ground], startPoint: .top, endPoint: .bottom) }
                .ignoresSafeArea()
                .transition(.opacity)
        }
    }

    private func content(_ person: PersonDetails) -> some View {
        VStack(spacing: 22) {
            VStack(spacing: 12) {
                CatalogImage(url: model.images.url(person.profilePath, .profile))
                    .frame(width: 150, height: 150)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(Palette.accentGradient, lineWidth: 3) }
                    .shadow(color: Palette.accent.opacity(0.5), radius: 24)
                Text(person.name)
                    .font(.system(size: 30, weight: .heavy))
                    .multilineTextAlignment(.center)
                if !facts(person).isEmpty {
                    Text(facts(person))
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.top, 24)
            .appear()

            if !person.biography.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(person.biography)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                        .lineSpacing(3)
                        .lineLimit(expanded ? nil : 5)
                        .fixedSize(horizontal: false, vertical: true)
                    if person.biography.count > 280 {
                        Button(expanded ? "Свернуть" : "Ещё") {
                            withAnimation(Motion.spring) { expanded.toggle() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .appear(delay: 0.06)
            }

            if !person.knownFor.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Фильмы и сериалы")
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(person.knownFor.prefix(60)) { item in
                            NavigationLink(value: Route.title(item)) {
                                PosterCard(item: item, images: model.images, width: 104)
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }
                .appear(delay: 0.12)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 40)
    }

    private func facts(_ person: PersonDetails) -> String {
        var parts: [String] = []
        if let department = person.department {
            parts.append(Self.department(department))
        }
        if let age = person.age {
            parts.append("\(age) " + Plural.form(age, "год", "года", "лет"))
        }
        if let place = person.placeOfBirth, !place.isEmpty { parts.append(place) }
        return parts.joined(separator: " · ")
    }

    private static func department(_ value: String) -> String {
        switch value {
        case "Acting": "Актёр"
        case "Directing": "Режиссёр"
        case "Writing": "Сценарист"
        case "Production": "Продюсер"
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
