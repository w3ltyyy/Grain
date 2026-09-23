import SwiftUI
import GrainMetadata
import GrainLibrary

/// Профиль: кто смотрит, сколько, что и что дальше.
///
/// Всё хранится на телефоне — аккаунтов нет. Здесь же история, «Буду
/// смотреть» и настройки.
struct ProfileScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("profileName") private var name = "Зритель"
    @AppStorage("heroTrailers") private var heroTrailers = true
    @AppStorage("episodeAlerts") private var episodeAlerts = false
    @AppStorage("firstLaunch") private var firstLaunch = Date().timeIntervalSince1970

    @State private var editingName = false
    @State private var confirmClear = false
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                header
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())

                stats
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))

                if !model.watchlist.items.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(model.watchlist.items) { item in
                                    NavigationLink(value: Route.title(item)) {
                                        PosterCard(item: item, images: model.images, width: 96)
                                    }
                                    .buttonStyle(.pressable)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } header: {
                        sectionHeader("Буду смотреть", count: model.watchlist.items.count)
                    }
                }

                historySection

                Section {
                    Toggle(isOn: $heroTrailers) {
                        Label("Трейлеры в афише", systemImage: "play.rectangle.on.rectangle")
                    }
                    Toggle(isOn: $episodeAlerts) {
                        Label("Новые серии", systemImage: "bell.badge")
                    }
                    .onChange(of: episodeAlerts) { _, enabled in
                        if enabled { Task { await EpisodeAlerts.enable(model: model) } }
                    }
                    NavigationLink {
                        SettingsScreen()
                    } label: {
                        Label("Настройки", systemImage: "gearshape")
                    }
                } header: {
                    sectionHeader("Приложение")
                } footer: {
                    Text("Уведомим, когда у сериалов из истории и «Буду смотреть» выйдет новая серия.")
                }
                .listRowBackground(Palette.surface)
                .tint(Palette.accent)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.ground)
            .navigationTitle("Профиль")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
            }
            .alert("Как вас зовут?", isPresented: $editingName) {
                TextField("Имя", text: $name)
                Button("Готово") {}
            }
            .confirmationDialog("Очистить историю?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) {
                    withAnimation(Motion.spring) {
                        for entry in model.history.recentTitles { model.forget(titleKey: entry.titleKey) }
                    }
                }
            } message: {
                Text("Пропадёт «Продолжить просмотр» и позиции во всех фильмах.")
            }
        }
    }

    // MARK: - Шапка

    private var header: some View {
        VStack(spacing: 12) {
            Button { editingName = true } label: {
                ZStack {
                    Circle()
                        .fill(Palette.accentGradient)
                        .frame(width: 96, height: 96)
                        .shadow(color: Palette.accent.opacity(0.55), radius: 22)
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: 42, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.pressable)
            Button { editingName = true } label: {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.title2.weight(.heavy))
                    Image(systemName: "pencil")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Palette.tertiary)
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            Text("Смотрит с \(Self.since(firstLaunch))")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .appear()
    }

    private var stats: some View {
        let hours = Int(model.history.totalWatched / 3600)
        let minutes = Int(model.history.totalWatched / 60)
        let finished = model.history.finishedCount
        return HStack(spacing: 10) {
            // Пока не набрался час — в минутах: «0 часов» выглядит как ничего.
            if hours > 0 {
                statTile(value: hours, label: Plural.form(hours, "час", "часа", "часов"), icon: "clock.fill")
            } else {
                statTile(value: minutes, label: Plural.form(minutes, "минута", "минуты", "минут"), icon: "clock.fill")
            }
            statTile(value: finished.movies, label: Plural.form(finished.movies, "фильм", "фильма", "фильмов"), icon: "film.fill")
            statTile(value: finished.episodes, label: Plural.form(finished.episodes, "серия", "серии", "серий"), icon: "tv.fill")
        }
        .appear(delay: 0.05)
    }

    private func statTile(value: Int, label: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(Palette.accentGradient)
            Text("\(value)")
                .font(.title2.weight(.heavy).monospacedDigit())
                .contentTransition(.numericText())
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Palette.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line.opacity(0.6))
        }
    }

    private func sectionHeader(_ title: String, count: Int? = nil) -> some View {
        HStack {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .textCase(nil)
            if let count {
                Text("\(count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.tertiary)
            }
        }
    }

    // MARK: - История

    @ViewBuilder
    private var historySection: some View {
        let entries = Array(model.history.recentTitles.prefix(40))
        Section {
            if entries.isEmpty {
                Text("Здесь появится всё, что вы посмотрите.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            ForEach(entries, id: \.titleKey) { entry in
                HistoryRow(entry: entry, images: model.images)
                    .contentShape(.rect)
                    .background {
                        if let item = entry.item {
                            NavigationLink(value: Route.title(item)) { EmptyView() }.opacity(0)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            withAnimation(Motion.spring) { model.forget(titleKey: entry.titleKey) }
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
            }
        } header: {
            HStack {
                sectionHeader("История")
                Spacer()
                if !entries.isEmpty {
                    Button("Очистить") { confirmClear = true }
                        .font(.subheadline)
                        .foregroundStyle(Palette.accent)
                        .textCase(nil)
                }
            }
        }
        .listRowBackground(Palette.surface)
    }

    private static func since(_ timestamp: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru")
        // MMMM в русской локали — родительный падеж: «с сентября».
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }
}

/// Строка истории: кадр, название, серия и сколько посмотрено.
private struct HistoryRow: View {
    let entry: WatchProgress
    let images: TMDBImages

    var body: some View {
        HStack(spacing: 12) {
            CatalogImage(url: images.url(entry.item?.backdropPath ?? entry.item?.posterPath, .backdrop))
                .frame(width: 88, height: 50)
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
                .overlay(alignment: .bottom) {
                    if !entry.isFinished {
                        ProgressBar(fraction: entry.fraction)
                            .padding(.horizontal, 5)
                            .padding(.bottom, 4)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.item?.title ?? entry.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(entry.isFinished ? Palette.seed : Palette.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(entry.updatedAt, format: .relative(presentation: .named))
                .font(.caption2)
                .foregroundStyle(Palette.tertiary)
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        var parts: [String] = []
        if let season = entry.season, let episode = entry.episode { parts.append("S\(season)E\(episode)") }
        parts.append(entry.isFinished ? "досмотрено" : "\(Int(entry.fraction * 100))%")
        return parts.joined(separator: " · ")
    }
}
