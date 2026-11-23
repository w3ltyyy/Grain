import SwiftUI

/// Каталог компонентов: все детали интерфейса во всех состояниях на одном
/// экране. По нему согласуется вид, не проходя весь сценарий приложения.
public struct GrainUICatalog: View {
    @State private var kind = "Всё"
    @State private var switchOn = true
    @State private var switchOff = false
    @State private var volume = 72.0
    @State private var query = ""
    @State private var search = "Интерстеллар"
    @State private var chips: Set<String> = ["Фантастика", "2010-е"]
    @State private var loading = false

    /// Пример для карточек: настоящие фильмы из каталога, если есть.
    public struct Sample: Sendable {
        public var title: String
        public var subtitle: String
        public var poster: URL?
        public var backdrop: URL?
        public var rating: Double

        public init(title: String, subtitle: String, poster: URL?, backdrop: URL?, rating: Double) {
            self.title = title
            self.subtitle = subtitle
            self.poster = poster
            self.backdrop = backdrop
            self.rating = rating
        }
    }

    let samples: [Sample]
    /// Без прокрутки — для снимка каталога целиком.
    let scrolls: Bool
    /// Раздел, к которому прокрутить: «colors», «buttons», «cards»…
    let focus: String?

    public init(samples: [Sample] = [], scrolls: Bool = true, focus: String? = nil) {
        self.samples = samples
        self.scrolls = scrolls
        self.focus = focus
    }

    private static let fallback = [
        Sample(title: "Интерстеллар", subtitle: "2014 · Фантастика", poster: nil, backdrop: nil, rating: 8.7),
        Sample(title: "Во все тяжкие", subtitle: "Сериал · 2008 · Драма", poster: nil, backdrop: nil, rating: 8.9),
        Sample(title: "Оппенгеймер", subtitle: "2023 · Драма", poster: nil, backdrop: nil, rating: 8.1),
        Sample(title: "Дюна: Часть вторая", subtitle: "2024 · Фантастика", poster: nil, backdrop: nil, rating: 8.2),
        Sample(title: "Паразиты", subtitle: "2019 · Триллер", poster: nil, backdrop: nil, rating: 8.5),
    ]

    private func sample(_ index: Int) -> Sample {
        let pool = samples.isEmpty ? Self.fallback : samples
        return pool[index % pool.count]
    }

    private func backdrop(_ index: Int) -> URL? { sample(index).backdrop }

    public var body: some View {
        if scrolls {
            ScrollViewReader { proxy in
                ScrollView { sheet }
                    .onChange(of: focus, initial: true) { _, section in
                        guard let section else { return }
                        proxy.scrollTo(section, anchor: .top)
                    }
            }
            .background(GColor.ground)
        } else {
            sheet.background(GColor.ground)
        }
    }

    private var sheet: some View {
            VStack(alignment: .leading, spacing: GSpace.xxxl) {
                header
                colors
                typography
                buttons
                controls
                display
                cards
                lists
                states
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.vertical, GSpace.xxl)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Разделы

    private var header: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            Text("Grain UI").gEyebrowStyle()
            Text("Каталог компонентов")
                .gDisplayStyle()
                .foregroundStyle(GColor.textPrimary)
            Text("Токены и детали интерфейса, общие для iPhone и Mac. Всё, из чего собраны экраны.")
                .font(.gBody)
                .foregroundStyle(GColor.textSecondary)
                .frame(maxWidth: 560, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, _ subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.gSection).tracking(-0.3).foregroundStyle(GColor.textPrimary)
                Text(subtitle).font(.gCaption).foregroundStyle(GColor.textTertiary)
            }
            content()
        }
        .id(Self.anchors[title] ?? title)
    }

    /// Якоря разделов для прокрутки.
    private static let anchors = [
        "Цвет": "colors", "Шрифт": "type", "Кнопки": "buttons", "Ввод и выбор": "controls",
        "Метки и прогресс": "display", "Карточки": "cards", "Списки": "lists", "Состояния": "states",
    ]

    private var colors: some View {
        section("Цвет", "Почти монохром: цвет даёт кадр, интерфейс — графит и серые") {
            let swatches: [(String, Color)] = [
                ("ground", GColor.ground), ("surface", GColor.surface), ("raised", GColor.raised),
                ("elevated", GColor.elevated), ("primary", GColor.primaryFill), ("accent", GColor.accent),
                ("text", GColor.textPrimary), ("secondary", GColor.textSecondary), ("tertiary", GColor.textTertiary),
                ("positive", GColor.positive), ("warning", GColor.warning), ("negative", GColor.negative),
            ]
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: GSpace.m)], spacing: GSpace.m) {
                ForEach(swatches, id: \.0) { name, color in
                    VStack(alignment: .leading, spacing: GSpace.s) {
                        RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                            .fill(color)
                            .frame(height: 54)
                            .overlay { RoundedRectangle(cornerRadius: GRadius.m, style: .continuous).strokeBorder(GColor.hairline) }
                        Text(name)
                            .font(.system(size: 11.5, weight: .medium).monospaced())
                            .foregroundStyle(GColor.textSecondary)
                    }
                }
            }
        }
    }

    private var typography: some View {
        section("Шрифт", "SF Pro: крупное — плотнее, мелкое — свободнее") {
            VStack(alignment: .leading, spacing: GSpace.m) {
                Text("Дюна: Часть вторая").gDisplayStyle()
                Text("Заголовок экрана").font(.gTitle)
                Text("Название секции").font(.gSection)
                Text("Подзаголовок карточки").font(.gHeadline)
                Text("Основной текст: Пол Атрейдес объединяется с фрименами, чтобы отомстить заговорщикам.")
                    .font(.gBody).foregroundStyle(GColor.textSecondary)
                Text("Подпись · 2024 · Фантастика").font(.gCaption).foregroundStyle(GColor.textTertiary)
                Text("Подпись прописными").gEyebrowStyle()
            }
            .foregroundStyle(GColor.textPrimary)
        }
    }

    private var buttons: some View {
        section("Кнопки", "Один компонент: вариант и размер. Наведение, нажатие, загрузка, неактивная") {
            VStack(alignment: .leading, spacing: GSpace.l) {
                ForEach(Array(GButton.Size.allCases.enumerated()), id: \.offset) { _, size in
                    FlowLayout(spacing: GSpace.s) {
                        GButton("Смотреть", symbol: "play.fill", variant: .primary, size: size) {}
                        GButton("Буду смотреть", symbol: "plus", variant: .secondary, size: size) {}
                        GButton("Все", variant: .ghost, size: size) {}
                        GButton("Акцент", variant: .accent, size: size) {}
                        GButton("Удалить", symbol: "trash", variant: .destructive, size: size) {}
                    }
                }
                FlowLayout(spacing: GSpace.s) {
                    GButton("Ищем раздачи", variant: .primary, isLoading: true) {}
                    GButton("Неактивна", variant: .primary) {}.disabled(true)
                    GIconButton("heart", variant: .secondary, help: "Буду смотреть") {}
                    GIconButton("heart", variant: .secondary, isOn: true, help: "В списке") {}
                    GIconButton("square.and.arrow.up", variant: .ghost, help: "Поделиться") {}
                    GIconButton("xmark", variant: .secondary, size: .small, help: "Закрыть") {}
                }
                ZStack {
                    RemoteImage(url: backdrop(0))
                        .frame(height: 150)
                        .overlay { Color.black.opacity(0.3) }
                    HStack(spacing: GSpace.s) {
                        GButton("Смотреть", symbol: "play.fill", variant: .primary, size: .large) {}
                        GButton("Трейлер", symbol: "play.rectangle", variant: .glass, size: .large) {}
                        GIconButton("plus", variant: .glass, size: .large, help: "Буду смотреть") {}
                    }
                }
                .clipShape(.rect(cornerRadius: GRadius.l, style: .continuous))
                // Поверх кадра — всегда тёмная схема: светлая кнопка видна
                // на любом кадре, какая бы тема ни была у приложения.
                .environment(\.colorScheme, .dark)
                GButton("Смотреть · Дубляж · 1080p", symbol: "play.fill", variant: .primary, size: .large, fullWidth: true) {}
                    .frame(maxWidth: 520)
            }
        }
    }

    private var controls: some View {
        section("Ввод и выбор", "Свои переключатели, сегменты, чипы, слайдер и поля") {
            VStack(alignment: .leading, spacing: GSpace.l) {
                GSegmented(["Всё", "Фильмы", "Сериалы"], selection: $kind, title: { $0 })
                FlowLayout(spacing: GSpace.s) {
                    ForEach(["Фантастика", "Драмы", "Комедии", "2010-е", "От 7★", "Корея"], id: \.self) { chip in
                        GChip(chip, isSelected: chips.contains(chip)) {
                            if chips.contains(chip) { chips.remove(chip) } else { chips.insert(chip) }
                        }
                    }
                    GChip("Фильтры", symbol: "slider.horizontal.3", count: chips.count) {}
                }
                VStack(spacing: GSpace.m) {
                    Toggle("Делиться на Wi‑Fi", isOn: $switchOn).toggleStyle(.grain)
                    Toggle("Трейлеры в афише", isOn: $switchOff).toggleStyle(.grain)
                }
                .font(.gBody)
                .foregroundStyle(GColor.textPrimary)
                .frame(maxWidth: 420)
                HStack(spacing: GSpace.m) {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(GColor.textSecondary)
                    GSlider(value: $volume, in: 0...200)
                    Text("\(Int(volume))%").font(.gCaption.monospacedDigit()).foregroundStyle(GColor.textSecondary)
                }
                .frame(maxWidth: 420)
                GSearchField("Фильм, сериал или актёр", text: $query).frame(maxWidth: 420)
                GTextField("Адрес индексатора", text: $search, symbol: "link").frame(maxWidth: 420)
            }
        }
    }

    private var display: some View {
        section("Метки и прогресс", "Бейджи, оценки, полосы, плашки") {
            VStack(alignment: .leading, spacing: GSpace.l) {
                FlowLayout(spacing: GSpace.s) {
                    GBadge("Новая серия")
                    GBadge("4K HDR", tone: .accent)
                    GBadge("312 сидов", symbol: "arrow.up", tone: .positive)
                    GBadge("Мало сидов", tone: .warning)
                    GBadge("Ошибка", tone: .negative)
                }
                HStack(spacing: GSpace.l) {
                    ZStack {
                        Color.gray.opacity(0.4)
                        HStack(spacing: GSpace.s) { GRatingBadge(8.6); GRatingBadge(6.9); GRatingBadge(5.4) }
                    }
                    .frame(width: 210, height: 44)
                    .clipShape(.rect(cornerRadius: GRadius.m))
                    HStack(spacing: GSpace.m) { GRatingLabel(8.6); GRatingLabel(6.9); GRatingLabel(5.4) }
                        .font(.gCaption)
                }
                VStack(alignment: .leading, spacing: GSpace.s) {
                    GProgressBar(0.68)
                    GProgressBar(0.32, tint: GColor.positive, height: 4)
                }
                .frame(maxWidth: 420)
                VStack(alignment: .leading, spacing: GSpace.s) {
                    GBanner("Раздача застряла — ищем другую с тем же переводом", isBusy: true)
                    GBanner("Переключились на живую раздачу", symbol: "checkmark.circle.fill", tone: .positive)
                    GBanner("Следующую серию с этим переводом не нашли", symbol: "exclamationmark.circle.fill", tone: .warning)
                }
            }
        }
    }

    private var cards: some View {
        section("Карточки", "Постер, кадр, топ. Подпись — под картинкой, рамка вместо тени") {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: GSpace.l) {
                        ForEach(0..<3, id: \.self) { index in
                            let item = sample(index)
                            GPosterCard(image: item.poster, title: item.title, subtitle: item.subtitle, rating: item.rating,
                                        badge: index == 1 ? "Новая серия" : nil)
                        }
                        GPosterCard(image: nil, title: "Нет постера", subtitle: "2019", rating: 5.8)
                    }
                    .padding(.vertical, 6)
                }
                .horizontalScrollRegion()
                .scrollClipDisabled()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: GSpace.l) {
                        GBackdropCard(image: backdrop(3), title: sample(3).title, subtitle: "S1·E7 · осталось 15 мин", progress: 0.68)
                        GBackdropCard(image: backdrop(4), title: sample(4).title, subtitle: "Сезон 2, серия 4", badge: "Новая серия")
                    }
                    .padding(.vertical, 6)
                }
                .horizontalScrollRegion()
                .scrollClipDisabled()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: GSpace.xl) {
                        ForEach(5..<8, id: \.self) { index in
                            let item = sample(index)
                            GRankCard(rank: index - 4, image: item.poster, title: item.title, subtitle: item.subtitle, rating: item.rating)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .horizontalScrollRegion()
                .scrollClipDisabled()
            }
        }
    }

    private var lists: some View {
        section("Списки", "Настройки и разделы профиля") {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                GListGroup("Загрузка", footer: "На Wi‑Fi приложение немного отдаёт другим: пиры охотнее делятся в ответ.") {
                    GListRow("Делиться на Wi‑Fi", symbol: "arrow.up.arrow.down") {
                        Toggle("", isOn: $switchOn).toggleStyle(.grain).labelsHidden()
                    }
                    GListRow("Потолок размера", subtitle: "Раздачи крупнее уходят вниз", symbol: "externaldrive") {
                        GChevron("20 ГБ")
                    }
                    GListRow("Кэш движка", symbol: "internaldrive") {
                        Text("1,2 ГБ").font(.gCallout).foregroundStyle(GColor.textSecondary)
                    }
                }
                GSheetHeader("Как смотреть", subtitle: "Интерстеллар · 2014") {}
                    .gCard()
            }
            .frame(maxWidth: 520)
        }
    }

    private var states: some View {
        section("Состояния", "Пусто, ошибка, загрузка") {
            HStack(alignment: .top, spacing: GSpace.l) {
                GEmptyState("Ничего не нашлось", symbol: "sparkle.magnifyingglass", message: "Попробуйте другое название или год.", art: .search)
                    .gCard(padding: 0)
                GEmptyState("Каталог не ответил", symbol: "wifi.exclamationmark", message: "Проверьте интернет или VPN.", art: .offline, actionTitle: "Повторить") {}
                    .gCard(padding: 0)
                VStack(alignment: .leading, spacing: GSpace.s) {
                    SkeletonBlock(cornerRadius: GRadius.card).frame(width: 110, height: 165)
                    SkeletonBlock(cornerRadius: 4).frame(width: 90, height: 10)
                    SkeletonBlock(cornerRadius: 4).frame(width: 60, height: 8)
                }
            }
        }
    }
}

#Preview("Каталог — тёмная") {
    GrainUICatalog().preferredColorScheme(.dark).frame(minWidth: 900, minHeight: 900)
}

#Preview("Каталог — светлая") {
    GrainUICatalog().preferredColorScheme(.light).frame(minWidth: 900, minHeight: 900)
}
