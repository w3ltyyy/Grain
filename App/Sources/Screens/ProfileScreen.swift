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
                LazyVStack(alignment: .leading, spacing: GSpace.section) {
                    header
                    VStack(alignment: .leading, spacing: GSpace.l) {
                        stats
                        taste
                        activity
                    }
                    .padding(.horizontal, GSpace.gutter)
                    .frame(maxWidth: GPlatform.isMac ? 1100 : .infinity, alignment: .leading)
                    continueRow
                    watchlistRow
                    history
                        .frame(maxWidth: GPlatform.isMac ? 1100 : .infinity, alignment: .leading)
                }
                .padding(.bottom, GSpace.xxxl)
            }
            .scrollIndicators(.hidden)
            .debugScrollable()
            .background(GColor.ground)
            .ignoresSafeArea(edges: .top)
            .hiddenNavigationBar()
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

    /// Шапка на размытом кадре того, что смотрели последним: профиль —
    /// тоже про кино, а не про анкету.
    private var header: some View {
        let last = model.history.recentTitles.first { $0.item?.backdropPath != nil }?.item
        return ZStack(alignment: .bottomLeading) {
            RemoteImage(url: model.images.url(last?.backdropPath, .backdrop))
                .blur(radius: 40)
                .scaleEffect(1.3)
                .opacity(last == nil ? 0 : 0.55)
                .overlay {
                    LinearGradient(colors: [GColor.ground.opacity(0.2), GColor.ground], startPoint: .top, endPoint: .bottom)
                }
                .clipped()
            HStack(alignment: .center, spacing: GSpace.l) {
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    Button { editingName = true } label: {
                        HStack(spacing: GSpace.s) {
                            Text(name)
                                .font(.gTitle)
                                .tracking(-0.6)
                                .foregroundStyle(GColor.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Image(systemName: "pencil")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(GColor.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    Text("Смотрит с \(Self.since(firstLaunch))")
                        .font(.gCallout)
                        .foregroundStyle(GColor.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.bottom, GSpace.xs)
        }
        .frame(height: GPlatform.isMac ? 240 : 200)
        #if os(iOS)
        // На Mac настройки — в боковой панели и в меню.
        .overlay(alignment: .topTrailing) {
            NavigationLink(value: Route.settings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: .circle)
                    .overlay { Circle().strokeBorder(GColor.hairline) }
            }
            .buttonStyle(.pressable(scale: 0.92))
            .accessibilityLabel("Настройки")
            .padding(.trailing, GSpace.gutter)
            .padding(.top, 58)
        }
        #endif
    }

    private var avatar: some View {
        // Пока имя не задано — силуэт: «З» от «Зрителя» читается как тройка.
        Group {
            if name == "Зритель" || name.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(GColor.textSecondary)
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(GColor.textPrimary)
            }
        }
        .frame(width: 72, height: 72)
        .background(GColor.raised, in: .circle)
        .overlay { Circle().strokeBorder(GColor.hairlineStrong) }
    }

    // MARK: - Цифры

    /// Три цифры в одной карточке — через тонкие линии, как в Linear.
    private var stats: some View {
        let seconds = model.history.totalWatched
        let hours = Int(seconds / 3600)
        let finished = model.history.finishedCount
        let time: (Int, String) = hours > 0
            ? (hours, Plural.form(hours, "час", "часа", "часов"))
            : (Int(seconds / 60), Plural.form(Int(seconds / 60), "минута", "минуты", "минут"))
        return HStack(spacing: 0) {
            number(time.0, time.1, symbol: "clock")
            Rectangle().fill(GColor.hairline).frame(width: 1, height: 44)
            number(finished.movies, Plural.form(finished.movies, "фильм", "фильма", "фильмов"), symbol: "film")
            Rectangle().fill(GColor.hairline).frame(width: 1, height: 44)
            number(finished.episodes, Plural.form(finished.episodes, "серия", "серии", "серий"), symbol: "tv")
            Rectangle().fill(GColor.hairline).frame(width: 1, height: 44)
            number(model.watchlist.items.count, "в списке", symbol: "heart")
        }
        .gCard(padding: GSpace.m)
    }

    private func number(_ value: Int, _ label: String, symbol: String) -> some View {
        VStack(spacing: 3) {
            Text("\(value)")
                .font(.system(size: GPlatform.isMac ? 28 : 24, weight: .semibold).monospacedDigit())
                .foregroundStyle(GColor.textPrimary)
                .contentTransition(.numericText())
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold))
                Text(label).lineLimit(1)
            }
            .font(.gCaption)
            .foregroundStyle(GColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Вкус

    /// Любимые жанры — чипами, каждый открывает свой жанр.
    @ViewBuilder
    private var taste: some View {
        let ids = TasteProfile(history: model.history, watchlist: model.watchlist).favoriteGenres.prefix(4)
        var seen = Set<Int>()
        let genres = ids.compactMap { id in GenreChoice.all.firstIndex { $0.movieID == id || $0.showID == id } }
            .filter { seen.insert($0).inserted }
        if !genres.isEmpty {
            VStack(alignment: .leading, spacing: GSpace.m) {
                Text("Чаще всего смотрите").gEyebrowStyle()
                FlowLayout(spacing: GSpace.s) {
                    ForEach(genres, id: \.self) { index in
                        GChip(GenreChoice.all[index].name, symbol: GenreChoice.all[index].symbol) {
                            model.profilePath.append(.genre(index))
                        }
                    }
                }
            }
            .gCard()
        }
    }

    // MARK: - Неделя за неделей

    /// Часы просмотра за последние восемь недель — тонкими столбиками.
    @ViewBuilder
    private var activity: some View {
        let weeks = Self.weeklyHours(model.history)
        if weeks.contains(where: { $0 > 0 }) {
            VStack(alignment: .leading, spacing: GSpace.m) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Активность").gEyebrowStyle()
                    Spacer()
                    Text(Self.hoursLabel(weeks.last ?? 0) + " на этой неделе")
                        .font(.gCaption)
                        .foregroundStyle(GColor.textSecondary)
                }
                let peak = max(weeks.max() ?? 1, 0.5)
                HStack(alignment: .bottom, spacing: GSpace.s) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { index, value in
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(index == weeks.count - 1 ? GColor.accent : GColor.raised)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(GColor.hairline)
                                }
                                .frame(height: max(4, 72 * value / peak))
                            Text(index == weeks.count - 1 ? "эта" : "\(weeks.count - 1 - index)н")
                                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(GColor.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 92, alignment: .bottom)
            }
            .gCard()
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
            GShelf("Смотрю сейчас") {
                ForEach(items) { item in
                    Button {
                        if let catalog = item.progress.item { model.profilePath.append(.title(catalog)) }
                    } label: {
                        ContinueCard(item: item, images: model.images)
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
            GShelf("Буду смотреть", subtitle: "\(items.count) \(Plural.form(items.count, "тайтл", "тайтла", "тайтлов"))") {
                ForEach(items) { item in
                    NavigationLink(value: Route.title(item)) {
                        PosterCard(item: item, images: model.images, width: GSize.posterSmall)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    // MARK: - История

    @ViewBuilder
    private var history: some View {
        let groups = Self.grouped(Array(model.history.recentTitles.prefix(60)))
        VStack(alignment: .leading, spacing: GSpace.l) {
            GSectionHeader("История", subtitle: groups.isEmpty ? nil : "Всё, что открывали",
                           actionTitle: "Очистить", action: groups.isEmpty ? nil : { confirmClear = true })
            if groups.isEmpty {
                GEmptyState("Пока пусто", symbol: "clock",
                            message: "Здесь будет всё, что вы посмотрите.", art: .history)
                    .gCard(padding: 0)
            }
            ForEach(groups, id: \.title) { group in
                GListGroup(group.title) {
                    ForEach(group.entries, id: \.titleKey) { entry in
                        historyRow(entry)
                    }
                }
            }
        }
        .padding(.horizontal, GSpace.gutter)
    }

    private func historyRow(_ entry: WatchProgress) -> some View {
        Button {
            if let item = entry.item { model.profilePath.append(.title(item)) }
        } label: {
            HStack(spacing: GSpace.m) {
                RemoteImage(url: model.images.url(entry.item?.posterPath, .posterSmall))
                    .frame(width: 38, height: 57)
                    .clipShape(.rect(cornerRadius: GRadius.s, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: GRadius.s, style: .continuous).strokeBorder(GColor.hairline)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.item?.title ?? entry.title)
                        .font(.gBody.weight(.medium))
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                    Text(Self.detail(entry))
                        .font(.gCaption)
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if entry.isFinished {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(GColor.positive)
                } else {
                    GProgressBar(entry.fraction, height: 3).frame(width: 44)
                }
                GChevron()
            }
            .padding(.horizontal, GSpace.m)
            .padding(.vertical, GSpace.s)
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
