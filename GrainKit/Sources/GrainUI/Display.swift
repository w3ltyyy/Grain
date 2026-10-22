import SwiftUI

// MARK: - Бейдж

/// Короткая метка: «НОВАЯ СЕРИЯ», «4K», «ЗАКРЕПЛЕНА».
public struct GBadge: View {
    public enum Tone: CaseIterable, Sendable {
        case neutral, accent, positive, warning, negative, onImage
    }

    let text: String
    var symbol: String? = nil
    var tone: Tone = .neutral

    public init(_ text: String, symbol: String? = nil, tone: Tone = .neutral) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)) }
            Text(text)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.5)
                .textCase(.uppercase)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(background, in: .rect(cornerRadius: GRadius.s, style: .continuous))
        .overlay {
            if tone == .neutral || tone == .onImage {
                RoundedRectangle(cornerRadius: GRadius.s, style: .continuous).strokeBorder(GColor.hairline)
            }
        }
    }

    private var foreground: Color {
        switch tone {
        case .neutral: GColor.textSecondary
        case .accent: GColor.accent
        case .positive: GColor.positive
        case .warning: GColor.warning
        case .negative: GColor.negative
        case .onImage: .white
        }
    }

    private var background: AnyShapeStyle {
        switch tone {
        case .neutral: AnyShapeStyle(GColor.raised)
        case .accent: AnyShapeStyle(GColor.accent.opacity(0.15))
        case .positive: AnyShapeStyle(GColor.positive.opacity(0.14))
        case .warning: AnyShapeStyle(GColor.warning.opacity(0.14))
        case .negative: AnyShapeStyle(GColor.negative.opacity(0.14))
        case .onImage: AnyShapeStyle(Color.black.opacity(0.55))
        }
    }
}

/// Оценка на постере: число цвета оценки на тёмном стекле.
public struct GRatingBadge: View {
    let value: Double

    public init(_ value: Double) {
        self.value = value
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill").font(.system(size: 8, weight: .bold))
            Text(String(format: "%.1f", value)).font(.system(size: 11, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(value >= 7.5 ? Color(hex: 0x30D158) : .white.opacity(0.92))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.62), in: .rect(cornerRadius: GRadius.s, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: GRadius.s, style: .continuous).strokeBorder(.white.opacity(0.08))
        }
    }
}

/// Оценка текстом рядом с подписью: «★ 8.2» цвета оценки.
public struct GRatingLabel: View {
    let value: Double

    public init(_ value: Double) {
        self.value = value
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill").font(.system(size: 9, weight: .bold))
            Text(String(format: "%.1f", value)).monospacedDigit()
        }
        .foregroundStyle(GColor.rating(value))
    }
}

// MARK: - Прогресс

/// Тонкая полоса просмотренного или загруженного.
public struct GProgressBar: View {
    let fraction: Double
    var tint: Color = GColor.accent
    var track: Color = GColor.hairlineStrong
    var height: CGFloat = 3

    public init(_ fraction: Double, tint: Color = GColor.accent, track: Color = GColor.hairlineStrong, height: CGFloat = 3) {
        self.fraction = fraction
        self.tint = tint
        self.track = track
        self.height = height
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint)
                    .frame(width: proxy.size.width * max(0, min(1, fraction)))
            }
        }
        .frame(height: height)
        .animation(GMotion.gentle, value: fraction)
    }
}

// MARK: - Спиннер

/// Вращающаяся дуга цвета текста. Системный индикатор на Mac не красится
/// и на светлой кнопке пропадает.
public struct GSpinner: View {
    var size: CGFloat = 16
    var lineWidth: CGFloat? = nil
    @State private var turning = false

    public init(size: CGFloat = 16, lineWidth: CGFloat? = nil) {
        self.size = size
        self.lineWidth = lineWidth
    }

    public var body: some View {
        let width = lineWidth ?? max(1.6, size / 8)
        // Цвет — от `foregroundStyle` вокруг, хвост дуги растворяется.
        Circle()
            .trim(from: 0.05, to: 0.78)
            .stroke(.foreground, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .mask {
                AngularGradient(colors: [.clear, .black], center: .center, startAngle: .degrees(18), endAngle: .degrees(280))
            }
            .padding(width / 2)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .frame(width: size, height: size)
            .onAppear {
                withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { turning = true }
            }
            .accessibilityLabel("Загрузка")
    }
}

// MARK: - Заглушки

/// Пробегающий блик — заглушка, пока грузится содержимое.
public struct Shimmer: View {
    @State private var phase: CGFloat = -1

    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            LinearGradient(colors: [.clear, GColor.textPrimary.opacity(0.06), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: proxy.size.width * 0.6)
                .offset(x: phase * proxy.size.width * 1.4)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}

/// Серый блок с бликом на месте будущей картинки или строки.
public struct SkeletonBlock: View {
    var cornerRadius: CGFloat = GRadius.m

    public init(cornerRadius: CGFloat = GRadius.m) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(GColor.surface)
            .overlay { Shimmer() }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Пустое состояние

/// 3D-иллюстрации пустых состояний: графит, дымчатое стекло, серебро.
/// У каждой — версия для тёмной и светлой темы в одном ассете.
public enum GIllustration: String, Sendable, CaseIterable {
    case downloads = "EmptyDownloads"
    case search = "EmptySearch"
    case history = "EmptyHistory"
    case offline = "EmptyOffline"

    public var image: Image { Image(rawValue, bundle: .module) }
}

/// Иллюстрация, которая едва заметно «дышит»: медленно поднимается и
/// опускается, как предмет на витрине.
public struct GIllustrationView: View {
    let art: GIllustration
    var size: CGFloat
    @State private var up = false

    public init(_ art: GIllustration, size: CGFloat) {
        self.art = art
        self.size = size
    }

    public var body: some View {
        art.image
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            // Картинки обрезаны по силуэту: размер — по большей стороне.
            .frame(maxWidth: size, maxHeight: size)
            .offset(y: up ? -4 : 3)
            .rotationEffect(.degrees(up ? -0.6 : 0.6))
            .onAppear {
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { up = true }
            }
            .accessibilityHidden(true)
    }
}

/// Пусто или ошибка: иллюстрация или значок, заголовок, пояснение и,
/// если есть выход, кнопка.
public struct GEmptyState: View {
    let symbol: String
    let title: String
    var message: String? = nil
    var art: GIllustration? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    public init(_ title: String, symbol: String, message: String? = nil, art: GIllustration? = nil,
                actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.art = art
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: GSpace.m) {
            if let art {
                GIllustrationView(art, size: GPlatform.isMac ? 240 : 200)
                    .padding(.bottom, GSpace.s)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(GColor.textTertiary)
                    .frame(width: 56, height: 56)
                    .background(GColor.surface, in: .rect(cornerRadius: GRadius.l, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: GRadius.l, style: .continuous).strokeBorder(GColor.hairline)
                    }
            }
            VStack(spacing: GSpace.xs) {
                Text(title)
                    .font(art == nil ? .gHeadline : .system(size: 19, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                if let message {
                    Text(message)
                        .font(.gCallout)
                        .foregroundStyle(GColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }
            }
            if let actionTitle, let action {
                GButton(actionTitle, variant: .secondary, size: .small, action: action)
                    .padding(.top, GSpace.xs)
            }
        }
        .padding(GSpace.xl)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Плашка

/// Плашка-уведомление: что произошло, без извинений. С вращением, пока
/// идёт работа.
public struct GBanner: View {
    let text: String
    var symbol: String = "info.circle.fill"
    var tone: GBadge.Tone = .neutral
    var isBusy = false

    public init(_ text: String, symbol: String = "info.circle.fill", tone: GBadge.Tone = .neutral, isBusy: Bool = false) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
        self.isBusy = isBusy
    }

    public var body: some View {
        HStack(spacing: 10) {
            if isBusy {
                GSpinner(size: 14).foregroundStyle(GColor.textSecondary)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconColor)
            }
            Text(text)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(GColor.textPrimary)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.regularMaterial, in: .capsule)
        .overlay { Capsule().strokeBorder(GColor.hairline) }
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }

    private var iconColor: Color {
        switch tone {
        case .positive: GColor.positive
        case .warning: GColor.warning
        case .negative: GColor.negative
        case .accent: GColor.accent
        case .neutral, .onImage: GColor.textSecondary
        }
    }
}

// MARK: - Разделитель

/// Тонкая линия-разделитель.
public struct GDivider: View {
    var inset: CGFloat = 0

    public init(inset: CGFloat = 0) {
        self.inset = inset
    }

    public var body: some View {
        Rectangle()
            .fill(GColor.hairline)
            .frame(height: 1)
            .padding(.leading, inset)
    }
}
