import SwiftUI
import GrainMetadata
import GrainLibrary

/// Профиль: кто смотрит, сколько и что.
///
/// Спокойный, как страница в хорошей библиотеке: имя, три цифры, вкус
/// одной строкой, неделя за неделей — сколько смотрели, дальше полки и
/// история по датам. Настройки — шестерёнкой в углу. Всё на телефоне,
/// аккаунтов нет.
struct ProfileScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("profileName") private var name = "Зритель"
    @AppStorage("firstLaunch") private var firstLaunch = Date().timeIntervalSince1970

    @State private var editingName = false
    @State private var confirmClear = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.profilePath) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    header
                    stats
                    if let taste = tasteLine { tasteView(taste) }
                    activity
                    continueRow
                    watchlistRow
                    history
                }
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .background(Palette.ground)
            #if os(iOS)
            // На Mac настройки — в боковой панели и в меню.
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(value: Route.settings) {
                        Image(systemName: "gearshape")
                    }
                }
            }
            #endif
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
        HStack(spacing: 14) {
            // Пока имя не задано — силуэт: «З» от «Зрителя» читается как тройка.
            Group {
                if name == "Зритель" || name.isEmpty {
                    Image(systemName: "person.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Palette.secondary)
                } else {
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .frame(width: 56, height: 56)
            .background(Palette.raised, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Button { editingName = true } label: {
                    Text(name)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.plain)
                Text("Смотрит с \(Self.since(firstLaunch))")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// Три цифры в ряд — без плиток и значков.
    private var stats: some View {
        let seconds = model.history.totalWatched
        let hours = Int(seconds / 3600)
        let finished = model.history.finishedCount
        let time: (Int, String) = hours > 0
            ? (hours, Plural.form(hours, "час", "часа", "часов"))
            : (Int(seconds / 60), Plural.form(Int(seconds / 60), "минута", "минуты", "минут"))
        return HStack(spacing: 0) {
            number(time.0, time.1)
            Divider().frame(height: 36)
            number(finished.movies, Plural.form(finished.movies, "фильм", "фильма", "фильмов"))
            Divider().frame(height: 36)
            number(finished.episodes, Plural.form(finished.episodes, "серия", "серии", "серий"))
        }
        .padding(.horizontal, 20)
    }

    private func number(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(size: 28, weight: .semibold).monospacedDigit())
            Text(label)
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// «Чаще всего — криминал, драмы и триллеры».
    private var tasteLine: String? {
        let taste = TasteProfile(history: model.history, watchlist: model.watchlist)
        let names = taste.favoriteGenres.compactMap(GenreNames.name).prefix(3)
        guard !names.isEmpty else { return nil }
        let list = names.count > 1
            ? names.dropLast().joined(separator: ", ") + " и " + names.last!
            : names[names.startIndex]
        return list
    }

    private func tasteView(_ list: String) -> some View {
        (Text("Чаще всего смотрите ").foregroundStyle(Palette.secondary) + Text(list).foregroundStyle(.primary))
            .font(.body)
            .padding(.horizontal, 20)
    }

    // MARK: - Неделя за неделей

    /// Часы просмотра за последние восемь недель — тонкими столбиками.
    @ViewBuilder
    private var activity: some View {
        let weeks = Self.weeklyHours(model.history)
        if weeks.contains(where: { $0 > 0 }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Активность")
                        .font(.headline)
                    Spacer()
                    Text(Self.hoursLabel(weeks.last ?? 0) + " на этой неделе")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                let peak = max(weeks.max() ?? 1, 0.5)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { index, value in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(index == weeks.count - 1 ? Palette.accent : Palette.raised)
                            .frame(height: max(3, 64 * value / peak))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 64, alignment: .bottom)
            }
            .padding(.horizontal, 20)
        }
    }

    static func weeklyHours(_ history: WatchHistory, weeks: Int = 8, now: Date = Date()) -> [Double] {
        var buckets = Array(repeating: 0.0, count: weeks)
        for entry in history.entries.values {
            let age = now.timeIntervalSince(entry.updatedAt) / (7 * 86_400)
            guard age >= 0, age < Double(weeks) else { continue }
            buckets[weeks - 1 - Int(age)] += min(entry.position, entry.duration) / 3600
        }
        return buckets
    }

    private static func hoursLabel(_ hours: Double) -> String {
        hours >= 1 ? String(format: "%.0f ч", hours) : "\(Int(hours * 60)) мин"
    }

    // MARK: - Полки

    @ViewBuilder
    private var continueRow: some View {
        let items = model.history.continueWatching(limit: 12)
        if !items.isEmpty {
            shelf("Смотрю сейчас") {
                ForEach(items) { item in
                    let progress = item.progress
                    Button {
                        if let catalog = progress.item { model.profilePath.append(.title(catalog)) }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CatalogImage(url: model.images.url(progress.item?.backdropPath ?? progress.item?.posterPath, .backdrop))
                                .frame(width: 176, height: 99)
                                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                                .overlay(alignment: .bottom) {
                                    if case .resume = item {
                                        ProgressBar(fraction: progress.fraction)
                                            .padding(.horizontal, 8)
                                            .padding(.bottom, 6)
                                    }
                                }
                            Text(progress.item?.title ?? progress.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(Self.detail(progress))
                                .font(.caption)
                                .foregroundStyle(Palette.secondary)
                        }
                        .frame(width: 176, alignment: .leading)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    @ViewBuilder
    private var watchlistRow: some View {
        let items = model.watchlist.items
        if !items.isEmpty {
            shelf("Буду смотреть", count: items.count) {
                ForEach(items) { item in
                    NavigationLink(value: Route.title(item)) {
                        PosterCard(item: item, images: model.images, width: 100)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    private func shelf<Content: View>(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.headline)
                if let count {
                    Text("\(count)").font(.subheadline).foregroundStyle(Palette.tertiary)
                }
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) { content() }
                    .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - История

    @ViewBuilder
    private var history: some View {
        let groups = Self.grouped(Array(model.history.recentTitles.prefix(60)))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("История").font(.headline)
                Spacer()
                if !groups.isEmpty {
                    Button("Очистить") { confirmClear = true }
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                }
            }
            if groups.isEmpty {
                Text("Здесь будет всё, что вы посмотрите.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            ForEach(groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title.uppercased())
                        .font(.caption.weight(.semibold))
                        .tracking(0.6)
                        .foregroundStyle(Palette.tertiary)
                        .padding(.bottom, 6)
                    ForEach(group.entries, id: \.titleKey) { entry in
                        historyRow(entry)
                        if entry.titleKey != group.entries.last?.titleKey {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func historyRow(_ entry: WatchProgress) -> some View {
        Button {
            if let item = entry.item { model.profilePath.append(.title(item)) }
        } label: {
            HStack(spacing: 12) {
                CatalogImage(url: model.images.url(entry.item?.posterPath, .posterSmall))
                    .frame(width: 42, height: 63)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.item?.title ?? entry.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(Self.detail(entry))
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Удалить из истории", systemImage: "trash", role: .destructive) {
                withAnimation(Motion.spring) { model.forget(titleKey: entry.titleKey) }
            }
        }
    }

    private static func detail(_ entry: WatchProgress) -> String {
        var parts: [String] = []
        if let season = entry.season, let episode = entry.episode {
            parts.append("Сезон \(season), серия \(episode)")
        }
        if entry.isFinished {
            parts.append("досмотрено")
        } else {
            let left = Int(entry.remaining / 60)
            parts.append(left >= 60 ? "осталось \(left / 60) ч \(left % 60) мин" : "осталось \(max(1, left)) мин")
        }
        return parts.joined(separator: " · ")
    }

    /// Сегодня, вчера, на этой неделе, в этом месяце, раньше.
    static func grouped(_ entries: [WatchProgress], now: Date = Date()) -> [(title: String, entries: [WatchProgress])] {
        let calendar = Calendar.current
        func bucket(_ date: Date) -> String {
            if calendar.isDateInToday(date) { return "Сегодня" }
            if calendar.isDateInYesterday(date) { return "Вчера" }
            if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) { return "На этой неделе" }
            if calendar.isDate(date, equalTo: now, toGranularity: .month) { return "В этом месяце" }
            return "Раньше"
        }
        var order: [String] = []
        var groups: [String: [WatchProgress]] = [:]
        for entry in entries {
            let title = bucket(entry.updatedAt)
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(entry)
        }
        return order.map { ($0, groups[$0]!) }
    }

    private static func since(_ timestamp: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru")
        // MMMM в русской локали — родительный падеж: «с сентября».
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }
}
