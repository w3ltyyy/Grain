import SwiftUI
import GrainMetadata

/// Подборка по жанру: цветная шапка и сетка постеров.
struct GenreScreen: View {
    let genre: GenreChoice
    let zoom: Namespace.ID?

    @Environment(AppModel.self) private var model
    @State private var kind: MediaKind = .movie
    @State private var items: [MediaSummary] = []
    @State private var isLoading = true
    @State private var error: String?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)]

    private var kinds: [MediaKind] {
        [genre.movieID.map { _ in MediaKind.movie }, genre.showID.map { _ in MediaKind.tv }].compactMap { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if kinds.count > 1 {
                    Picker("Что показывать", selection: $kind) {
                        Text("Фильмы").tag(MediaKind.movie)
                        Text("Сериалы").tag(MediaKind.tv)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                }
                grid
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Palette.ground)
        .ignoresSafeArea(edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: kind)
        .task(id: kind) { await load() }
        .onAppear { if let first = kinds.first, !kinds.contains(kind) { kind = first } }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: genre.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: genre.symbol)
                .font(.system(size: 170, weight: .bold))
                .foregroundStyle(.white.opacity(0.16))
                .rotationEffect(.degrees(-12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: 30, y: -20)
            LinearGradient(colors: [.clear, Palette.ground], startPoint: .center, endPoint: .bottom)
            Text(genre.name)
                .font(.system(size: 40, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 10)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .frame(height: 250)
        .clipped()
        .visualEffect { content, proxy in
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            return content.scaleEffect(1 + pull / 250, anchor: .bottom)
        }
    }

    @ViewBuilder
    private var grid: some View {
        if let error, items.isEmpty {
            ContentUnavailableView("Не загрузилось", systemImage: "wifi.exclamationmark", description: Text(error))
        } else if isLoading && items.isEmpty {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(0..<12, id: \.self) { _ in
                    SkeletonBlock(cornerRadius: 12).aspectRatio(2 / 3, contentMode: .fit)
                }
            }
            .padding(.horizontal, 16)
        } else {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(items) { item in
                    let source = "genre-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: zoom == nil ? nil : source)) {
                        PosterCard(item: item, images: model.images, width: 104)
                            .modifier(ZoomSource(id: source, namespace: zoom))
                    }
                    .buttonStyle(.pressable)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .padding(.horizontal, 16)
            .animation(Motion.spring, value: items.map(\.id))
        }
    }

    /// Две страницы — около сорока тайтлов: для подборки хватает.
    private func load() async {
        let id = kind == .movie ? genre.movieID : genre.showID
        guard let id else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let first = model.catalog.discover(kind: kind, genre: id, page: 1)
            async let second = model.catalog.discover(kind: kind, genre: id, page: 2)
            let loaded = try await first + ((try? await second) ?? [])
            var seen = Set<Int>()
            items = loaded.filter { seen.insert($0.id).inserted }
            error = nil
        } catch let failure as TMDBClient.TMDBError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Источник зум-перехода, если пространство для него есть.
struct ZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}
