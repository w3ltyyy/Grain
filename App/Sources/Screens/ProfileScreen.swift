import SwiftUI
import GrainMetadata
import GrainLibrary

/// Профиль: кто смотрит, сколько и что.
///
/// Шапка — стена из постеров того, что смотрели и отложили, наклонённая
/// и приглушённая, под зерном плёнки: профиль киномана, а не анкета. На
/// ней — имя крупно и цифры, набранные как типографика, без карточек.
/// Ниже вкус и активность (на Mac — рядом), полки и история по датам.
struct ProfileScreen: View {
    @Environment(AppModel.self) private var model
    private var name: String { model.currentProfile.name }
    @State private var nameDraft = ""
    @State private var choosingProfile = false
    @State private var showingRecap = false
    @AppStorage("firstLaunch") private var firstLaunch = Date().timeIntervalSince1970

    @State private var editingName = false
    @State private var confirmClear = false
    /// Популярное — для стены, пока у зрителя нет ни истории, ни рекомендаций.
    @State private var trendingWall: [MediaSummary] = []

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.profilePath) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: GSpace.section) {
                    header
                    // На Mac всё — одной колонкой посередине окна, полки тоже:
                    // прижатая влево, колонка оставляла справа пустоту.
                    insights
                        .padding(.horizontal, GSpace.gutter)
                        .pageColumn()
                    recapEntry
                        .padding(.horizontal, GSpace.gutter)
                        .pageColumn()
                    continueRow.pageColumn()
                    watchlistRow.pageColumn()
                    history.pageColumn()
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
                TextField("Имя", text: $nameDraft)
                Button("Готово") { model.renameProfile(model.activeProfile, to: nameDraft) }
                Button("Отмена", role: .cancel) {}
            }
            .growingPanel(isPresented: $showingRecap, source: "recap", width: 520, height: 820) {
                YearRecapScreen(recap: yearRecap, images: model.images, name: name)
                    .presentationDragIndicator(.visible)
                    .closableSheet(width: 520, height: 820)
            }
            .growingPanel(isPresented: $choosingProfile, source: "profiles", width: 520, height: 520) {
                ProfilePicker()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .closableSheet(width: 520, height: 520)
            }
            .popsOnSwipeBack {
                guard !model.profilePath.isEmpty else { return }
                withAnimation(Motion.spring) { _ = model.profilePath.removeLast() }
            }
            .task {
                guard trendingWall.isEmpty, model.recommendations.forYou.isEmpty else { return }
                trendingWall = (try? await model.catalog.trending()) ?? []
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

    /// Постеры для стены: история, потом «Буду смотреть», потом то, что
    /// популярно, — чтобы и у нового зрителя шапка не была пустой.
    private var wallItems: [MediaSummary] {
        var seen = Set<String>()
        let pool = model.history.recentTitles.compactMap(\.item)
            + model.watchlist.items
            + model.recommendations.forYou.map(\.item)
            + trendingWall
        return pool.filter { $0.posterPath != nil && seen.insert("\($0.kind.rawValue):\($0.id)").inserted }
            .prefix(24).map { $0 }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            PosterWall(items: wallItems, images: model.images)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: GColor.ground.opacity(0.35), location: 0),
                            .init(color: GColor.ground.opacity(0.55), location: 0.45),
                            .init(color: GColor.ground.opacity(0.92), location: 0.82),
                            .init(color: GColor.ground, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .overlay {
                    LinearGradient(colors: [GColor.ground.opacity(0.7), .clear],
                                   startPoint: .leading, endPoint: UnitPoint(x: 0.7, y: 0.5))
                }
                .overlay { FilmGrain(animated: false).opacity(0.55) }
                .clipped()

            VStack(alignment: .leading, spacing: GSpace.l) {
                HStack(alignment: .center, spacing: GSpace.l) {
                    Button { choosingProfile = true } label: { avatar.panelSource("profiles") }
                        .buttonStyle(.pressable(scale: 0.94))
                        .help("Кто смотрит?")
                        .accessibilityLabel("Сменить зрителя")
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            nameDraft = name == "Зритель" ? "" : name
                            editingName = true
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: GSpace.s) {
                                Text(name)
                                    .font(.system(size: GPlatform.isMac ? 48 : 34, weight: .semibold))
                                    .tracking(GPlatform.isMac ? -1.2 : -0.8)
                                    .foregroundStyle(GColor.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                Image(systemName: "pencil")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(GColor.textTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Изменить имя")
                        HStack(spacing: 8) {
                            Text("Смотрит с \(Self.since(firstLaunch))")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(GColor.textSecondary)
                            if model.profiles.count > 1 {
                                Button { choosingProfile = true } label: {
                                    Text("Сменить зрителя")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(GColor.textPrimary.opacity(0.85))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                // Четыре нуля у нового зрителя выглядят грустно — цифры
                // появляются с первым просмотром или отложенным фильмом.
                if hasStats { stats.transition(.opacity) }
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.bottom, GSpace.s)
            .pageColumn()
        }
        .frame(height: GPlatform.isMac ? 400 : 360)
        #if os(iOS)
        // На Mac настройки — в нижней панели и в меню.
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
        ProfileAvatar(profile: model.currentProfile, size: 72)
    }

    // MARK: - Итоги года

    private var yearRecap: WatchRecap {
        WatchRecap(history: model.history, year: Calendar.current.component(.year, from: Date()))
    }

    /// «Итоги 2026 · 142 часа» — открывает карточку, которой можно поделиться.
    @ViewBuilder
    private var recapEntry: some View {
        let recap = yearRecap
        if !recap.isEmpty {
            Button { showingRecap = true } label: {
                HStack(spacing: GSpace.m) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(.white.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Итоги \(String(recap.year))")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GColor.textPrimary)
                        Text("\(YearRecapCard.duration(recap.seconds)) кино · карточка, которой можно поделиться")
                            .font(.gCaption)
                            .foregroundStyle(GColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    GChevron()
                }
                .padding(GSpace.m)
                .background(GColor.surface, in: .rect(cornerRadius: GRadius.l, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(GColor.hairline) }
                .contentShape(.rect)
                .panelSource("recap")
            }
            .buttonStyle(.pressable(scale: 0.98))
        }
    }

    // MARK: - Цифры

    /// Цифры — крупным шрифтом прямо на шапке, без карточки и рамок.
    private var hasStats: Bool {
        model.history.totalWatched >= 60 || !model.watchlist.items.isEmpty
    }

    private var stats: some View {
        let seconds = model.history.totalWatched
        let hours = Int(seconds / 3600)
        let finished = model.history.finishedCount
        let time: (Int, String) = hours > 0
            ? (hours, Plural.form(hours, "час", "часа", "часов"))
            : (Int(seconds / 60), Plural.form(Int(seconds / 60), "минута", "минуты", "минут"))
        return HStack(alignment: .firstTextBaseline, spacing: GPlatform.isMac ? 40 : 22) {
            number(time.0, time.1)
            number(finished.movies, Plural.form(finished.movies, "фильм", "фильма", "фильмов"))
            number(finished.episodes, Plural.form(finished.episodes, "серия", "серии", "серий"))
            number(model.watchlist.items.count, "в списке")
        }
    }

    private func number(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.system(size: GPlatform.isMac ? 34 : 26, weight: .light).monospacedDigit())
                .foregroundStyle(GColor.textPrimary)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(GColor.textTertiary)
                .lineLimit(1)
        }
    }

    /// Вкус и активность: на Mac — рядом, на телефоне — одно под другим.
    @ViewBuilder
    private var insights: some View {
        #if os(macOS)
        HStack(alignment: .top, spacing: GSpace.l) {
            taste.frame(maxWidth: .infinity, alignment: .leading)
            activity.frame(maxWidth: .infinity, alignment: .leading)
        }
        #else
        VStack(alignment: .leading, spacing: GSpace.l) {
            taste
            activity
        }
        #endif
    }

    // MARK: - Вкус

    /// Любимые жанры — чипами, каждый открывает свой жанр.
    @ViewBuilder
    private var taste: some View {
        let ids = TasteProfile(history: model.history, watchlist: model.watchlist, startingGenres: model.startingGenres)
            .favoriteGenres.prefix(4)
        var seen = Set<Int>()
        let genres = ids.compactMap { id in GenreChoice.all.firstIndex { $0.movieID == id || $0.showID == id } }
            .filter { seen.insert($0).inserted }
        if !genres.isEmpty {
            VStack(alignment: .leading, spacing: GSpace.m) {
                // Пока смотреть нечего, жанры — из знакомства: «чаще всего» было бы неправдой.
                Text(model.history.recentTitles.isEmpty ? "Любимые жанры" : "Чаще всего смотрите").gEyebrowStyle()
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
                            Capsule()
                                .fill(index == weeks.count - 1
                                      ? AnyShapeStyle(GColor.textPrimary)
                                      : AnyShapeStyle(GColor.textPrimary.opacity(value > 0 ? 0.22 : 0.08)))
                                .frame(width: 10, height: max(10, 72 * value / peak))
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
            if groups.isEmpty { emptyHistory }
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

    /// Пустая история — одной строкой: большая картинка выталкивала
    /// подпись под нижнюю панель, а сказать тут нечего, кроме «начните».
    private var emptyHistory: some View {
        HStack(spacing: GSpace.m) {
            Image(systemName: "clock")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(GColor.textTertiary)
                .frame(width: 40, height: 40)
                .background(GColor.raised, in: .rect(cornerRadius: GRadius.m, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Пока пусто")
                    .font(.gBody.weight(.medium))
                    .foregroundStyle(GColor.textPrimary)
                Text("Здесь будет всё, что вы откроете")
                    .font(.gCaption)
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: GSpace.s)
            GButton("Найти", symbol: "magnifyingglass", variant: .secondary, size: .small) {
                model.selectedTab = "search"
            }
        }
        .gCard()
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
                    GProgressBar(entry.fraction, height: 4).frame(width: 44)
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

/// Стена постеров: три ряда, наклонённые, ряды сдвинуты друг от друга.
/// Неподвижная — шапка, а не витрина.
private struct PosterWall: View {
    let items: [MediaSummary]
    let images: TMDBImages

    var body: some View {
        GeometryReader { proxy in
            let width: CGFloat = GPlatform.isMac ? 150 : 104
            let height = width * 1.5
            let perRow = max(1, Int(ceil(proxy.size.width * 1.4 / (width + 12))) + 1)
            VStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(0..<perRow, id: \.self) { column in
                            poster(at: row * perRow + column)
                                .frame(width: width, height: height)
                        }
                    }
                    .offset(x: CGFloat(row) * -width * 0.45)
                }
            }
            .rotationEffect(.degrees(-9))
            .offset(x: -width * 0.6, y: -height * 0.55)
            .opacity(items.isEmpty ? 0 : 0.6)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .background { if items.isEmpty { LinearGradient(colors: [GColor.accent.opacity(0.18), GColor.ground], startPoint: .topTrailing, endPoint: .bottomLeading) } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func poster(at index: Int) -> some View {
        if items.isEmpty {
            Color.clear
        } else {
            RemoteImage(url: images.url(items[index % items.count].posterPath, .poster))
                .clipShape(.rect(cornerRadius: GRadius.m, style: .continuous))
        }
    }
}

/// Кружок зрителя: первая буква имени на его цвете. Пока имя не задано —
/// силуэт: «З» от «Зрителя» читается как тройка.
struct ProfileAvatar: View {
    let profile: ViewerProfile
    var size: CGFloat = 56

    var body: some View {
        Group {
            if profile.name == "Зритель" || profile.name.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                Text(profile.initial)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background {
            Circle().fill(LinearGradient(colors: [profile.color, profile.color.opacity(0.55)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { Circle().strokeBorder(.white.opacity(0.18)) }
    }
}

/// «Кто смотрит?» — выбрать, добавить, переименовать или удалить зрителя.
struct ProfilePicker: View {
    @Environment(AppModel.self) private var model
    private var dismiss = DismissSurface()
    @State private var adding = false
    @State private var draft = ""
    @State private var removing: ViewerProfile?

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Кто смотрит?")
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(GColor.textPrimary)
                Text("У каждого — своя история, «Буду смотреть» и выбор озвучек.")
                    .font(.gCallout)
                    .foregroundStyle(GColor.textSecondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: GSpace.l)], alignment: .leading, spacing: GSpace.l) {
                ForEach(model.profiles) { profile in
                    Button {
                        model.switchProfile(to: profile.id)
                        dismiss()
                    } label: {
                        VStack(spacing: 8) {
                            ProfileAvatar(profile: profile, size: 72)
                                .overlay {
                                    if profile.id == model.activeProfile {
                                        Circle().strokeBorder(GColor.textPrimary, lineWidth: 2).padding(-4)
                                    }
                                }
                            Text(profile.name)
                                .font(.system(size: 13, weight: profile.id == model.activeProfile ? .semibold : .regular))
                                .foregroundStyle(GColor.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable(scale: 0.95))
                    .contextMenu {
                        if profile.id != ViewerProfile.main, profile.id != model.activeProfile {
                            Button("Удалить", systemImage: "trash", role: .destructive) { removing = profile }
                        }
                    }
                }
                Button { draft = ""; adding = true } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(GColor.textSecondary)
                            .frame(width: 72, height: 72)
                            .overlay { Circle().strokeBorder(GColor.hairlineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])) }
                        Text("Добавить")
                            .font(.system(size: 13))
                            .foregroundStyle(GColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable(scale: 0.95))
            }
            Spacer(minLength: 0)
            Text("Удалить зрителя — долгое нажатие на кружок. Основного и того, кто смотрит сейчас, удалить нельзя.")
                .font(.gCaption)
                .foregroundStyle(GColor.textTertiary)
        }
        .padding(GSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GColor.ground)
        .alert("Новый зритель", isPresented: $adding) {
            TextField("Имя", text: $draft)
            Button("Добавить") {
                let name = draft.trimmingCharacters(in: .whitespaces)
                let profile = model.addProfile(named: name.isEmpty ? "Зритель" : name)
                model.switchProfile(to: profile.id)
                dismiss()
            }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Удалить «\(removing?.name ?? "")»?", isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            Button("Удалить вместе с историей", role: .destructive) {
                if let removing { model.deleteProfile(removing.id) }
                removing = nil
            }
        } message: {
            Text("Пропадут его история, «Буду смотреть» и выбор озвучек.")
        }
    }
}

private extension View {
    /// Колонка профиля: на Mac не шире 1100 и посередине окна.
    func pageColumn() -> some View {
        frame(maxWidth: GPlatform.isMac ? 1100 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
