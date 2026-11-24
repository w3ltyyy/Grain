import SwiftUI
import GrainMetadata
import GrainLibrary

/// Профиль: кто смотрит, сколько и что.
///
/// Шапка — кадр того, что смотрели последним, как у карточки фильма: профиль
/// киномана, а не анкета. На нём — кто смотрит (переключатель растёт из
/// своей кнопки), имя крупно и цифры жирным. Ниже — что смотрим сейчас,
/// список, итоги года карточкой с постерами и дневник по дням.
struct ProfileScreen: View {
    @Environment(AppModel.self) private var model
    private var name: String { model.currentProfile.name }
    @State private var nameDraft = ""
    @State private var choosingProfile = false
    @State private var showingRecap = false
    @AppStorage("firstLaunch") private var firstLaunch = Date().timeIntervalSince1970

    @State private var editingName = false
    @State private var confirmClear = false
    /// Сколько записей дневника показано.
    @State private var diaryLimit = 6

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.profilePath) {
            ScrollView {
                // Плотнее, чем лента главной: профиль — сводка, а не витрина.
                LazyVStack(alignment: .leading, spacing: GSpace.xl + 2) {
                    header
                    continueRow.pageColumn()
                    board
                        .padding(.horizontal, GSpace.gutter)
                        .pageColumn()
                    diary.pageColumn()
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
            .growingPanel(isPresented: $choosingProfile, source: "profiles", width: 560, height: 560) {
                ProfilePicker()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .closableSheet(width: 560, height: 560)
            }
            .popsOnSwipeBack {
                guard !model.profilePath.isEmpty else { return }
                withAnimation(Motion.spring) { _ = model.profilePath.removeLast() }
            }
            .confirmationDialog("Очистить историю?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) {
                    withAnimation(Motion.spring) {
                        for entry in model.history.recentTitles { model.forget(titleKey: entry.titleKey) }
                    }
                }
            } message: {
                Text("Пропадут «Смотрю сейчас» и позиции во всех фильмах \(name == "Зритель" ? "этого зрителя" : "зрителя «\(name)»").")
            }
        }
    }

    // MARK: - Шапка

    /// Последнее, что смотрели, — его кадр в шапке.
    private var lastWatched: MediaSummary? {
        model.history.recentTitles.lazy.compactMap(\.item).first { $0.backdropPath != nil }
            ?? model.watchlist.items.first { $0.backdropPath != nil }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let lastWatched {
                    CatalogImage(url: model.images.url(lastWatched.backdropPath, .backdropLarge))
                } else {
                    GColor.surface
                }
            }
            .frame(height: Self.headerHeight)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.55), location: 0),
                        .init(color: .black.opacity(0.15), location: 0.35),
                        .init(color: .black.opacity(0.65), location: 0.72),
                        .init(color: GColor.ground, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .overlay { FilmGrain(animated: false).opacity(0.4) }
            // Оттянули — кадр растёт вместе с затемнением.
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                return content.scaleEffect(y > 0 ? 1 + y / Self.headerHeight : 1, anchor: .bottom)
            }

            VStack(alignment: .leading, spacing: GSpace.l) {
                Button {
                    nameDraft = name == "Зритель" ? "" : name
                    editingName = true
                } label: {
                    Text(name)
                        .font(.system(size: GPlatform.isMac ? 56 : 42, weight: .bold))
                        .tracking(GPlatform.isMac ? -1.6 : -1.2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.pressable(scale: 0.98))
                .help("Изменить имя")
                .accessibilityHint("Изменить имя")

                Text(subtitle)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .padding(.top, -GSpace.s)

            }
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, GSpace.gutter + 4)
            .padding(.bottom, GSpace.s)
            .pageColumn()
        }
        .frame(height: Self.headerHeight)
        // Кто смотрит — сверху слева, настройки — справа.
        .overlay(alignment: .top) {
            HStack {
                whoIsWatching
                Spacer()
                #if os(iOS)
                NavigationLink(value: Route.settings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.35), in: .circle)
                }
                .buttonStyle(.pressable(scale: 0.9))
                .accessibilityLabel("Настройки")
                #endif
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.top, GPlatform.isMac ? 56 : 58)
            .pageColumn()
        }
    }

    private static var headerHeight: CGFloat { GPlatform.isMac ? 400 : 350 }

    /// «Мама · сменить» — кружок и имя зрителя капсулой; растит выбор зрителя.
    private var whoIsWatching: some View {
        Button { choosingProfile = true } label: {
            HStack(spacing: 8) {
                ProfileAvatar(profile: model.currentProfile, size: 30)
                Text(model.profiles.count > 1 ? "Сменить зрителя" : "Зрители")
                    .font(.system(size: 14, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(.white)
            .padding(.leading, 5)
            .padding(.trailing, 14)
            .frame(height: 40)
            .background(.black.opacity(0.35), in: .capsule)
            .panelSource("profiles")
        }
        .buttonStyle(.pressable(scale: 0.95))
        .accessibilityLabel("Кто смотрит: \(name). Сменить зрителя")
    }

    /// «Смотрит с ноября 2026 · последним — «Интерстеллар»».
    private var subtitle: String {
        var parts = ["Смотрит с \(Self.since(firstLaunch))"]
        if let last = model.history.recentTitles.first?.item?.title { parts.append("последним — «\(last)»") }
        let elsewhere = model.sync.devices(watching: model.activeProfile)
        if !elsewhere.isEmpty { parts.append("ещё на \(elsewhere.joined(separator: ", "))") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Итоги года

    private var yearRecap: WatchRecap {
        WatchRecap(history: model.history, year: Calendar.current.component(.year, from: Date()))
    }

    /// Профиль плитками, как пульт настроек: в каждой одно значение крупно и
    /// картинка к нему. Информации много, но она разложена по ячейкам, а не
    /// идёт сплошным текстом.
    @ViewBuilder
    private var board: some View {
        let recap = yearRecap
        let finished = model.history.finishedCount
        let weeks = Self.weeklyHours(model.history)
        let hasWeeks = weeks.contains { $0 > 0 }
        let genre = favoriteGenres.first
        if model.history.recentTitles.isEmpty && model.watchlist.items.isEmpty {
            starterTile
        } else {
            let gap: CGFloat = GSpace.m
            VStack(spacing: gap) {
                if GPlatform.isMac {
                    HStack(alignment: .top, spacing: gap) {
                        if !recap.isEmpty { yearTile(recap).frame(maxWidth: .infinity) }
                        if !model.watchlist.items.isEmpty { watchlistTile.frame(maxWidth: .infinity) }
                    }
                    HStack(alignment: .top, spacing: gap) {
                        moviesTile(finished.movies)
                        episodesTile(finished.episodes)
                        if hasWeeks { weekTile(weeks) }
                        if let genre { genreTile(genre) }
                    }
                } else {
                    if !recap.isEmpty { yearTile(recap) }
                    HStack(alignment: .top, spacing: gap) {
                        moviesTile(finished.movies)
                        episodesTile(finished.episodes)
                    }
                    if hasWeeks || genre != nil {
                        HStack(alignment: .top, spacing: gap) {
                            if hasWeeks { weekTile(weeks) }
                            if let genre { genreTile(genre) }
                        }
                    }
                    if !model.watchlist.items.isEmpty { watchlistTile }
                }
            }
        }
    }

    /// Плитка профиля: подпись словом сверху, значение — снизу.
    private func tile<Content: View>(_ label: String, minHeight: CGFloat = 132,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(GColor.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            content()
        }
        .padding(GSpace.l)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
    }

    private func bigNumber(_ value: String, _ unit: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 34, weight: .bold).monospacedDigit())
                .tracking(-1)
                .contentTransition(.numericText())
            if let unit {
                Text(unit)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GColor.textSecondary)
            }
        }
        .foregroundStyle(GColor.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func yearTile(_ recap: WatchRecap) -> some View {
        Button { showingRecap = true } label: {
            HStack(alignment: .center, spacing: GSpace.m) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text("Ваш \(String(recap.year))")
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GColor.textSecondary)
                    Spacer(minLength: GSpace.s)
                    Text(YearRecapCard.duration(recap.seconds))
                        .font(.system(size: GPlatform.isMac ? 40 : 36, weight: .bold).monospacedDigit())
                        .tracking(-1)
                        .foregroundStyle(GColor.textPrimary)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("кино за год")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(GColor.textSecondary)
                }
                Spacer(minLength: 0)
                posterFan(recap.topTitles.prefix(3).map(\.item))
            }
            .padding(GSpace.l)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
            .background(GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
            .contentShape(.rect)
            .panelSource("recap")
        }
        .buttonStyle(.pressable(scale: 0.98))
    }

    /// Досмотренные фильмы: число и их постеры стопкой.
    private func moviesTile(_ count: Int) -> some View {
        let posters = model.history.recentTitles.filter { $0.isFinished && $0.episode == nil }
            .compactMap(\.item).prefix(3)
        // Досмотренных пока нет — показываем начатые, а не грустный ноль.
        let started = model.history.recentTitles.filter { !$0.isFinished && $0.episode == nil }.count
        let shown = count > 0 ? count : started
        let caption = count > 0 ? Plural.form(count, "досмотрен", "досмотрено", "досмотрено")
            : started > 0 ? "смотрю сейчас" : "пока нет"
        let stack = count > 0 ? Array(posters)
            : Array(model.history.recentTitles.filter { $0.episode == nil }.compactMap(\.item).prefix(3))
        return tile("Фильмы") {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    bigNumber(shown > 0 ? "\(shown)" : "—")
                    Text(caption)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(GColor.textSecondary)
                }
                Spacer(minLength: 0)
                posterStack(stack)
            }
        }
    }

    /// Серии: сколько досмотрено и из скольких сериалов.
    private func episodesTile(_ count: Int) -> some View {
        let shows = Set(model.history.entries.values.filter { $0.episode != nil }.map(\.titleKey)).count
        let posters = model.history.recentTitles.filter { $0.episode != nil }.compactMap(\.item).prefix(3)
        return tile("Серии") {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    bigNumber(count > 0 || shows > 0 ? "\(count)" : "—")
                    Text(shows > 0 ? "из \(shows) \(Plural.form(shows, "сериала", "сериалов", "сериалов"))" : "пока нет")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(GColor.textSecondary)
                }
                Spacer(minLength: 0)
                posterStack(Array(posters))
            }
        }
    }

    private func weekTile(_ weeks: [Double]) -> some View {
        let peak = max(weeks.max() ?? 1, 0.5)
        return tile("Эта неделя") {
            VStack(alignment: .leading, spacing: GSpace.s) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { index, value in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(index == weeks.count - 1 ? AnyShapeStyle(GColor.textPrimary)
                                  : AnyShapeStyle(GColor.textPrimary.opacity(value > 0 ? 0.28 : 0.1)))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(6, 34 * value / peak))
                    }
                }
                .frame(height: 34, alignment: .bottom)
                bigNumber(Self.hoursLabel(weeks.last ?? 0))
            }
        }
    }

    private func genreTile(_ index: Int) -> some View {
        let genre = GenreChoice.all[index]
        return Button { model.profilePath.append(.genre(index)) } label: {
            tile("Любимый жанр") {
                VStack(alignment: .leading, spacing: GSpace.s) {
                    Image(systemName: genre.symbol)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Text(genre.name)
                        .font(.system(size: 22, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .buttonStyle(.pressable(scale: 0.97))
    }

    /// «Буду смотреть» плиткой с постерами в ряд — каждый открывает карточку.
    private var watchlistTile: some View {
        let items = model.watchlist.items
        return VStack(alignment: .leading, spacing: GSpace.m) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Буду смотреть")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GColor.textSecondary)
                Text("\(items.count)")
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(GColor.textPrimary)
            }
            ScrollView(.horizontal) {
                HStack(spacing: GSpace.s) {
                    ForEach(items) { item in
                        NavigationLink(value: Route.title(item)) {
                            RemoteImage(url: model.images.url(item.posterPath, .posterSmall))
                                .frame(width: 76, height: 114)
                                .clipShape(.rect(cornerRadius: GRadius.m, style: .continuous))
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .horizontalScrollRegion()
        }
        .padding(GSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
    }

    /// Новый зритель — одна плитка вместо пустых нулей.
    private var starterTile: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text("Здесь соберётся ваш год в кино")
                .font(.system(size: 20, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(GColor.textPrimary)
            Text("Фильмы, серии, любимые жанры и неделя за неделей.")
                .font(.system(size: 15))
                .foregroundStyle(GColor.textSecondary)
            GButton("Найти фильм", symbol: "magnifyingglass", variant: .secondary) {
                model.selectedTab = "search"
            }
        }
        .padding(GSpace.l + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GColor.surface, in: .rect(cornerRadius: 26, style: .continuous))
    }

    /// Три постера стопкой — маленькие, в углу плитки.
    private func posterStack(_ items: [MediaSummary]) -> some View {
        ZStack(alignment: .bottomTrailing) {
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, item in
                RemoteImage(url: model.images.url(item.posterPath, .posterSmall))
                    .frame(width: 34, height: 51)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    .offset(x: CGFloat(-index) * 14, y: CGFloat(-index) * 4)
            }
        }
        .frame(width: 34 + 28, height: 59, alignment: .bottomTrailing)
        .accessibilityHidden(true)
    }

    /// Год одной карточкой: часы крупно, чем чаще всего, недели маленькими
    /// столбиками и постеры веером. Нажатие — итоги целиком.
    @ViewBuilder
    private var yearCard: some View {
        let recap = yearRecap
        let weeks = Self.weeklyHours(model.history)
        if !recap.isEmpty {
            Button { showingRecap = true } label: {
                VStack(alignment: .leading, spacing: GSpace.l) {
                    HStack(alignment: .top, spacing: GSpace.m) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text("Ваш \(String(recap.year))")
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(GColor.textSecondary)
                            Text(YearRecapCard.duration(recap.seconds))
                                .font(.system(size: GPlatform.isMac ? 40 : 34, weight: .bold).monospacedDigit())
                                .tracking(-1)
                                .foregroundStyle(GColor.textPrimary)
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                            if let genres = genreLine {
                                Text(genres)
                                    .font(.system(size: 15))
                                    .foregroundStyle(GColor.textSecondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        posterFan(recap.topTitles.prefix(3).map(\.item))
                    }
                    if weeks.contains(where: { $0 > 0 }) { weeksStrip(weeks) }
                }
                .padding(GSpace.l + 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GColor.surface, in: .rect(cornerRadius: GRadius.xl, style: .continuous))
                .contentShape(.rect)
                .panelSource("recap")
            }
            .buttonStyle(.pressable(scale: 0.98))
        }
    }

    /// «Чаще всего — фантастика и драмы».
    private var genreLine: String? {
        let names = favoriteGenres.prefix(2).map { GenreChoice.all[$0].name.lowercased() }
        guard !names.isEmpty else { return nil }
        return "Чаще всего — " + names.joined(separator: " и ")
    }

    /// Восемь недель низкими столбиками в строку и подпись про эту неделю.
    private func weeksStrip(_ weeks: [Double]) -> some View {
        let peak = max(weeks.max() ?? 1, 0.5)
        return HStack(alignment: .bottom, spacing: GSpace.m) {
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(index == weeks.count - 1 ? AnyShapeStyle(GColor.textPrimary)
                              : AnyShapeStyle(GColor.textPrimary.opacity(value > 0 ? 0.28 : 0.1)))
                        .frame(width: 14, height: max(8, 40 * value / peak))
                }
            }
            .frame(height: 40, alignment: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.hoursLabel(weeks.last ?? 0))
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .foregroundStyle(GColor.textPrimary)
                Text("на этой неделе")
                    .font(.system(size: 13))
                    .foregroundStyle(GColor.textSecondary)
            }
        }
    }

    /// Три постера веером — самое смотренное за год.
    private func posterFan(_ items: [MediaSummary]) -> some View {
        let width: CGFloat = GPlatform.isMac ? 84 : 66
        return ZStack {
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, item in
                RemoteImage(url: model.images.url(item.posterPath, .posterSmall))
                    .frame(width: width, height: width * 1.5)
                    .clipShape(.rect(cornerRadius: GRadius.m, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 6)
                    .rotationEffect(.degrees(Double(index) * 8 - 4))
                    .offset(x: CGFloat(index) * width * 0.42)
            }
        }
        .frame(width: width * 1.9, height: width * 1.6)
        .accessibilityHidden(true)
    }

    // MARK: - Цифры

    /// Цифры в шапке — когда их хотя бы две: одни «17 минут» повторяли бы
    /// карточку года ниже.
    private var hasStats: Bool {
        let finished = model.history.finishedCount
        let count = [model.history.totalWatched >= 60, finished.movies > 0, finished.episodes > 0,
                     !model.watchlist.items.isEmpty].filter { $0 }.count
        return count >= 2
    }

    private var stats: some View {
        let seconds = model.history.totalWatched
        let hours = Int(seconds / 3600)
        let finished = model.history.finishedCount
        let time: (Int, String) = hours > 0
            ? (hours, Plural.form(hours, "час", "часа", "часов"))
            : (Int(seconds / 60), Plural.form(Int(seconds / 60), "минута", "минуты", "минут"))
        return HStack(alignment: .firstTextBaseline, spacing: GPlatform.isMac ? 40 : 24) {
            // Нули не показываем: «0 фильмов» у нового зрителя — грустная анкета.
            if time.0 > 0 { number(time.0, time.1) }
            if finished.movies > 0 { number(finished.movies, Plural.form(finished.movies, "фильм", "фильма", "фильмов")) }
            if finished.episodes > 0 { number(finished.episodes, Plural.form(finished.episodes, "серия", "серии", "серий")) }
            if !model.watchlist.items.isEmpty { number(model.watchlist.items.count, "в списке") }
        }
    }

    private func number(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)")
                .font(.system(size: GPlatform.isMac ? 34 : 28, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
    }

    // MARK: - Жанры и недели

    private var favoriteGenres: [Int] {
        let ids = TasteProfile(history: model.history, watchlist: model.watchlist, startingGenres: model.startingGenres)
            .favoriteGenres.prefix(4)
        var seen = Set<Int>()
        return ids.compactMap { id in GenreChoice.all.firstIndex { $0.movieID == id || $0.showID == id } }
            .filter { seen.insert($0).inserted }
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

    // MARK: - Дневник

    /// Всё, что открывали, по дням — как дневник: день крупно, под ним
    /// фильмы строками с постером и прогрессом. Без рамок списка.
    @ViewBuilder
    private var diary: some View {
        let all = model.history.recentTitles
        let groups = Self.grouped(Array(all.prefix(diaryLimit)))
        VStack(alignment: .leading, spacing: GSpace.l) {
            GSectionHeader("Дневник", subtitle: groups.isEmpty ? nil : "Всё, что открывали",
                           actionTitle: "Очистить", action: groups.isEmpty ? nil : { confirmClear = true })
            if groups.isEmpty { emptyDiary }
            ForEach(groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: GSpace.s) {
                    Text(group.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GColor.textSecondary)
                    VStack(spacing: 2) {
                        ForEach(group.entries, id: \.titleKey) { entry in
                            diaryRow(entry)
                        }
                    }
                    .padding(.horizontal, -GSpace.s)
                }
            }
            if all.count > diaryLimit {
                GButton(diaryLimit <= 6 ? "Вся история · \(all.count)" : "Показать ещё", variant: .secondary, size: .small) {
                    withAnimation(GMotion.grow) { diaryLimit += diaryLimit <= 6 ? 24 : 30 }
                }
            }
        }
        .padding(.horizontal, GSpace.gutter)
    }

    /// Пустой дневник — одна строка и действие.
    private var emptyDiary: some View {
        HStack(spacing: GSpace.m) {
            Text("Здесь будет всё, что вы откроете")
                .font(.system(size: 15))
                .foregroundStyle(GColor.textSecondary)
            Spacer(minLength: GSpace.s)
            GButton("Найти фильм", symbol: "magnifyingglass", variant: .secondary, size: .small) {
                model.selectedTab = "search"
            }
        }
    }

    private func diaryRow(_ entry: WatchProgress) -> some View {
        Button {
            if let item = entry.item { model.profilePath.append(.title(item)) }
        } label: {
            DiaryRow(entry: entry, poster: model.images.url(entry.item?.posterPath, .posterSmall), detail: Self.detail(entry))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Удалить из дневника", systemImage: "trash", role: .destructive) {
                withAnimation(Motion.spring) { model.forget(titleKey: entry.titleKey) }
            }
        }
    }

    private static func detail(_ entry: WatchProgress) -> String {
        var parts: [String] = []
        if let season = entry.season, let episode = entry.episode {
            parts.append("S\(season) · E\(episode)")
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

/// Строка дневника: постер, название, где остановились, и кольцо
/// прогресса — или галочка, если досмотрено.
private struct DiaryRow: View {
    let entry: WatchProgress
    let poster: URL?
    let detail: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: GSpace.m) {
            RemoteImage(url: poster)
                .frame(width: 46, height: 69)
                .clipShape(.rect(cornerRadius: GRadius.s, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.item?.title ?? entry.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            ZStack {
                Circle().stroke(GColor.textPrimary.opacity(0.12), lineWidth: 4)
                if entry.isFinished {
                    Circle().fill(GColor.textPrimary)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(GColor.ground)
                } else {
                    Circle()
                        .trim(from: 0, to: max(0.04, entry.fraction))
                        .stroke(GColor.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 30, height: 30)
        }
        .padding(GSpace.s)
        .background(GColor.surface.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: GRadius.l, style: .continuous))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(GMotion.fade, value: hovering)
    }
}

/// Кружок зрителя: первая буква имени на его цвете — плотная заливка, без
/// перелива и кромки. Пока имя не задано — силуэт.
struct ProfileAvatar: View {
    let profile: ViewerProfile
    var size: CGFloat = 56

    var body: some View {
        Group {
            if profile.name == "Зритель" || profile.name.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(profile.initial)
                    .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background(profile.color, in: .circle)
    }
}

/// «Кто смотрит?» — зрители крупными кружками. Под каждым — где он сейчас
/// смотрит: «здесь», «на MacBook Air». Нажатие — переключиться; долгое —
/// переименовать, сменить цвет или удалить.
struct ProfilePicker: View {
    /// Спрашиваем после привязки нового устройства.
    var firstTime = false
    @Environment(AppModel.self) private var model
    private var dismiss = DismissSurface()
    @State private var adding = false
    @State private var draft = ""
    @State private var renaming: ViewerProfile?
    @State private var removing: ViewerProfile?
    @Namespace private var ring

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            VStack(alignment: .leading, spacing: 6) {
                Text(firstTime ? "Кто смотрит на этом устройстве?" : "Кто смотрит?")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(GColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(firstTime
                     ? "Зрители пришли с другого устройства. У каждого — своя история и список."
                     : "У каждого — своя история, «Буду смотреть» и озвучки. Зрители общие на всех связанных устройствах.")
                    .font(.system(size: 15))
                    .foregroundStyle(GColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 132), spacing: GSpace.l)],
                      alignment: .leading, spacing: GSpace.xl) {
                ForEach(model.profiles) { profile in
                    profileButton(profile)
                }
                Button { draft = ""; adding = true } label: {
                    VStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(GColor.textPrimary)
                            .frame(width: 84, height: 84)
                            .background(GColor.raised, in: .circle)
                        Text("Добавить")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(GColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable(scale: 0.94))
            }
            Spacer(minLength: 0)
        }
        .padding(GSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GColor.ground)
        .sensoryFeedback(.selection, trigger: model.activeProfile)
        .alert("Новый зритель", isPresented: $adding) {
            TextField("Имя", text: $draft)
            Button("Добавить") {
                let name = draft.trimmingCharacters(in: .whitespaces)
                let profile = model.addProfile(named: name.isEmpty ? "Зритель" : name)
                choose(profile)
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Имя зрителя", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Имя", text: $draft)
            Button("Готово") {
                if let renaming { model.renameProfile(renaming.id, to: draft) }
                renaming = nil
            }
            Button("Отмена", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Удалить «\(removing?.name ?? "")»?", isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            Button("Удалить вместе с историей", role: .destructive) {
                if let removing { model.deleteProfile(removing.id) }
                removing = nil
            }
        } message: {
            Text("Пропадут его история, «Буду смотреть» и озвучки — на всех связанных устройствах.")
        }
    }

    private func profileButton(_ profile: ViewerProfile) -> some View {
        let active = profile.id == model.activeProfile
        return Button { choose(profile) } label: {
            VStack(spacing: 10) {
                ProfileAvatar(profile: profile, size: 84)
                    .padding(5)
                    .background {
                        if active {
                            Circle().strokeBorder(GColor.textPrimary, lineWidth: 3)
                                .matchedGeometryEffect(id: "ring", in: ring)
                        }
                    }
                VStack(spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                    Text(whereWatching(profile))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.94))
        .contextMenu {
            Button("Переименовать", systemImage: "pencil") { draft = profile.name; renaming = profile }
            Menu("Цвет", systemImage: "paintpalette") {
                ForEach(ViewerProfile.palette.indices, id: \.self) { index in
                    Button(Self.colorName(index)) { model.recolorProfile(profile.id, to: index) }
                }
            }
            if profile.id != ViewerProfile.main, !active {
                Button("Удалить", systemImage: "trash", role: .destructive) { removing = profile }
            }
        }
    }

    /// «здесь», «на MacBook Air», «здесь и на iPad».
    private func whereWatching(_ profile: ViewerProfile) -> String {
        let elsewhere = model.sync.devices(watching: profile.id)
        let here = profile.id == model.activeProfile
        switch (here, elsewhere.isEmpty) {
        case (true, true): return "смотрит здесь"
        case (true, false): return "здесь и на \(elsewhere.joined(separator: ", "))"
        case (false, false): return "на \(elsewhere.joined(separator: ", "))"
        case (false, true): return " "
        }
    }

    private func choose(_ profile: ViewerProfile) {
        withAnimation(GMotion.grow) { model.switchProfile(to: profile.id) }
        model.sync.asksWhoIsWatching = false
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            dismiss()
        }
    }

    private static func colorName(_ index: Int) -> String {
        ["Синий", "Коралловый", "Зелёный", "Янтарный", "Фиолетовый", "Бирюзовый"][index % 6]
    }
}

private extension View {
    /// Колонка профиля: на Mac не шире 1100 и посередине окна.
    func pageColumn() -> some View {
        frame(maxWidth: GPlatform.isMac ? 1100 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
