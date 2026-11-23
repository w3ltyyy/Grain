import SwiftUI

// MARK: - Заголовок секции

/// Заголовок секции: название, под ним — тихое пояснение, справа —
/// «Все», если подборку можно открыть целиком.
public struct GSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String = "Все"
    var action: (() -> Void)? = nil

    public init(_ title: String, subtitle: String? = nil, actionTitle: String = "Все", action: (() -> Void)? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: GSpace.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.gSection)
                    .tracking(-0.3)
                    .foregroundStyle(GColor.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: GSpace.s)
            if let action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        Text(actionTitle)
                        Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(GButtonStyle(variant: .ghost, size: .small))
            }
        }
    }
}

/// Горизонтальная лента с заголовком. Края не обрезают тень и подъём
/// карточек, а прокрутка встаёт на карточку, а не посреди неё.
public struct GShelf<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var action: (() -> Void)? = nil
    var spacing: CGFloat = GSpace.l
    @ViewBuilder let content: () -> Content

    public init(_ title: String, subtitle: String? = nil, spacing: CGFloat = GSpace.l, action: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.spacing = spacing
        self.action = action
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: GSpace.m + 2) {
            GSectionHeader(title, subtitle: subtitle, action: action)
                .padding(.horizontal, GSpace.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    content()
                }
                .scrollTargetLayout()
                .padding(.horizontal, GSpace.gutter)
                .padding(.vertical, 6)
            }
            .horizontalScrollRegion()
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
            .padding(.vertical, -6)
        }
    }
}

// MARK: - Список настроек

/// Группа строк: заголовок прописными, строки на общей поверхности,
/// пояснение под ней.
public struct GListGroup<Content: View>: View {
    var header: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: () -> Content

    public init(_ header: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.header = header
        self.footer = footer
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            if let header {
                Text(header)
                    .gEyebrowStyle()
                    .padding(.horizontal, GSpace.xs)
            }
            VStack(spacing: 0) {
                _VariadicView.Tree(GListDividedLayout()) { content() }
            }
            .background(GColor.surface, in: .rect(cornerRadius: GRadius.l, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(GColor.hairline)
            }
            if let footer {
                Text(footer)
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, GSpace.xs)
            }
        }
    }
}

/// Строки группы с линиями между ними — но не после последней.
private struct GListDividedLayout: _VariadicView_MultiViewRoot {
    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        ForEach(children) { child in
            child
            if child.id != last {
                GDivider(inset: 52)
            }
        }
    }
}

/// Строка настроек: значок в квадрате, название, пояснение и что-то
/// справа — переключатель, значение, стрелка.
public struct GListRow<Trailing: View>: View {
    var symbol: String? = nil
    var symbolTint: Color = GColor.textSecondary
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    public init(_ title: String, subtitle: String? = nil, symbol: String? = nil, symbolTint: Color = GColor.textSecondary, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.symbolTint = symbolTint
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: GSpace.m) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(symbolTint)
                    .frame(width: 28, height: 28)
                    .background(GColor.raised, in: .rect(cornerRadius: 7, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(GColor.hairline) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.gBody)
                    .foregroundStyle(GColor.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: GSpace.s)
            // Своего размера: переключатель со скрытой подписью иначе
            // тянется на всю строку и переносит название.
            trailing().fixedSize()
        }
        .padding(.horizontal, GSpace.m)
        .padding(.vertical, GPlatform.isMac ? 10 : 12)
        .contentShape(.rect)
    }
}

public extension GListRow where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, symbol: String? = nil, symbolTint: Color = GColor.textSecondary) {
        self.init(title, subtitle: subtitle, symbol: symbol, symbolTint: symbolTint) { EmptyView() }
    }
}

/// Стрелка «дальше» в строке.
public struct GChevron: View {
    var value: String? = nil

    public init(_ value: String? = nil) {
        self.value = value
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let value {
                Text(value)
                    .font(.gCallout)
                    .foregroundStyle(GColor.textSecondary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GColor.textTertiary)
        }
    }
}

// MARK: - Шапка листа

/// Шапка листа: заголовок, подпись и крестик. Esc на Mac закрывает.
public struct GSheetHeader: View {
    let title: String
    var subtitle: String? = nil
    let onClose: () -> Void

    public init(_ title: String, subtitle: String? = nil, onClose: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
    }

    public var body: some View {
        HStack(alignment: .top, spacing: GSpace.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.gCallout)
                        .foregroundStyle(GColor.textSecondary)
                }
            }
            Spacer(minLength: 0)
            GIconButton("xmark", variant: .secondary, size: .small, help: "Закрыть", action: onClose)
                .keyboardShortcut(.cancelAction)
        }
    }
}

// MARK: - Раскладка «в строку с переносом»

/// Чипы и теги: в строку, а что не влезло — на следующую.
public struct FlowLayout: Layout {
    var spacing: CGFloat = GSpace.s

    public init(spacing: CGFloat = GSpace.s) {
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + CGFloat(max(0, rows.count - 1)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let isFirst = rows[rows.count - 1].indices.isEmpty
            if !isFirst, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            let first = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += first ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

// MARK: - Движение

/// Карточка приподнимается под курсором (Mac) — так видно, что она живая.
public struct HoverLift: ViewModifier {
    var scale: CGFloat = 1.03
    @State private var hovering = false

    public func body(content: Content) -> some View {
        content
            .scaleEffect(hovering ? scale : 1)
            .brightness(hovering ? 0.03 : 0)
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Наклон под курсором: карточка поворачивается к мыши на несколько
/// градусов, по ней скользит блик — как глянцевая открытка в руке. На
/// iPhone курсора нет, и карточка остаётся ровной.
public struct GTilt: ViewModifier {
    var degrees: Double = 7
    var cornerRadius: CGFloat = GRadius.card
    @State private var point: CGPoint?
    @State private var size: CGSize = .zero

    public func body(content: Content) -> some View {
        let x = point.map { ($0.x / max(1, size.width)) - 0.5 } ?? 0
        let y = point.map { ($0.y / max(1, size.height)) - 0.5 } ?? 0
        content
            .overlay {
                // Блик идёт за курсором, мягкий и почти незаметный.
                if let point {
                    RadialGradient(colors: [.white.opacity(0.16), .clear], center: .init(
                        x: point.x / max(1, size.width), y: point.y / max(1, size.height)
                    ), startRadius: 0, endRadius: max(size.width, size.height) * 0.7)
                    .blendMode(.plusLighter)
                    .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .rotation3DEffect(.degrees(-y * degrees), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(x * degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .scaleEffect(point == nil ? 1 : 1.035)
            .shadow(color: .black.opacity(point == nil ? 0 : 0.35), radius: 18, x: -x * 10, y: 10 - y * 6)
            .animation(.spring(response: 0.35, dampingFraction: 0.75), value: point == nil)
            .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.8), value: point)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): point = location
                case .ended: point = nil
                }
            }
    }
}

private struct AppearModifier: ViewModifier {
    let delay: Double
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 14)
            .onAppear {
                guard !visible else { return }
                withAnimation(GMotion.spring.delay(delay)) { visible = true }
            }
    }
}

public extension View {
    func hoverLift(_ scale: CGFloat = 1.03) -> some View { modifier(HoverLift(scale: scale)) }

    /// Наклон и блик под курсором — для постеров.
    func gTilt(_ degrees: Double = 7, cornerRadius: CGFloat = GRadius.card) -> some View {
        modifier(GTilt(degrees: degrees, cornerRadius: cornerRadius))
    }

    /// Появление снизу с задержкой по порядку — для лент и секций.
    func appear(delay: Double = 0) -> some View { modifier(AppearModifier(delay: delay)) }

    /// Карточки ленты слегка уменьшаются и тускнеют у краёв экрана — лента
    /// читается как объём, а не как таблица.
    func shelfTransition() -> some View {
        scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content
                .scaleEffect(phase.isIdentity ? 1 : 0.94, anchor: .bottom)
                .opacity(phase.isIdentity ? 1 : 0.55)
        }
    }
}
