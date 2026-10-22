import SwiftUI

// MARK: - Карточка-контейнер

/// Поверхность с тонкой рамкой — для блоков внутри экрана.
public struct GCardModifier: ViewModifier {
    var padding: CGFloat = GSpace.l
    var radius: CGFloat = GRadius.l
    var fill: Color = GColor.surface

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(fill, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(GColor.hairline)
            }
    }
}

public extension View {
    func gCard(padding: CGFloat = GSpace.l, radius: CGFloat = GRadius.l, fill: Color = GColor.surface) -> some View {
        modifier(GCardModifier(padding: padding, radius: radius, fill: fill))
    }
}

// MARK: - Постер

/// Постер: картинка 2:3 с тонкой рамкой и оценкой в углу, под ней —
/// название и подпись. На Mac приподнимается под курсором.
public struct GPosterCard: View {
    let image: URL?
    let title: String
    var subtitle: String? = nil
    var rating: Double? = nil
    var badge: String? = nil
    var width: CGFloat = GSize.poster

    public init(image: URL?, title: String, subtitle: String? = nil, rating: Double? = nil, badge: String? = nil, width: CGFloat = GSize.poster) {
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.rating = rating
        self.badge = badge
        self.width = width
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            GPosterArt(image: image, rating: rating, badge: badge)
                .frame(width: width, height: width * 1.5)
                .hoverLift()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.gCardTitle)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

/// Картинка постера с рамкой и оценкой. Размер задаёт тот, кто вставляет,
/// — в сетке это колонка.
public struct GPosterArt: View {
    let image: URL?
    var rating: Double? = nil
    var badge: String? = nil

    public init(image: URL?, rating: Double? = nil, badge: String? = nil) {
        self.image = image
        self.rating = rating
        self.badge = badge
    }

    public var body: some View {
        RemoteImage(url: image)
            .clipShape(.rect(cornerRadius: GRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GRadius.card, style: .continuous).strokeBorder(GColor.hairline)
            }
            .overlay(alignment: .bottomLeading) {
                if let rating, rating > 0 {
                    GRatingBadge(rating).padding(7)
                }
            }
            .overlay(alignment: .topLeading) {
                if let badge {
                    GBadge(badge, tone: .onImage).padding(7)
                }
            }
    }
}

// MARK: - Кадр

/// Широкая карточка-кадр 16:9: «Продолжить просмотр», «Сейчас выходят».
/// Прогресс — тонкой полосой по низу кадра, подпись — под кадром.
public struct GBackdropCard: View {
    let image: URL?
    let title: String
    var subtitle: String? = nil
    var progress: Double? = nil
    var badge: String? = nil
    var rating: Double? = nil
    var width: CGFloat = GSize.wide
    var showsPlay = true

    @State private var hovering = false

    public init(image: URL?, title: String, subtitle: String? = nil, progress: Double? = nil, badge: String? = nil, rating: Double? = nil, width: CGFloat = GSize.wide, showsPlay: Bool = true) {
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.progress = progress
        self.badge = badge
        self.rating = rating
        self.width = width
        self.showsPlay = showsPlay
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            RemoteImage(url: image)
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    // Затемнение под полосой и значком — на светлом кадре
                    // они иначе теряются.
                    LinearGradient(colors: [.clear, .black.opacity(progress == nil ? 0 : 0.45)], startPoint: .center, endPoint: .bottom)
                }
                .overlay {
                    if showsPlay {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(.ultraThinMaterial, in: .circle)
                            .overlay { Circle().strokeBorder(.white.opacity(0.2)) }
                            .environment(\.colorScheme, .dark)
                            .opacity(hovering || !GPlatform.isMac ? 1 : 0)
                            .scaleEffect(hovering ? 1 : 0.9)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress {
                        GProgressBar(progress, tint: .white, track: .white.opacity(0.25))
                            .padding(.horizontal, 10)
                            .padding(.bottom, 9)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let badge { GBadge(badge, tone: .onImage).padding(8) }
                }
                .overlay(alignment: .bottomLeading) {
                    if progress == nil, let rating, rating > 0 { GRatingBadge(rating).padding(8) }
                }
                .clipShape(.rect(cornerRadius: GRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: GRadius.card, style: .continuous).strokeBorder(GColor.hairline)
                }
                .scaleEffect(hovering ? 1.02 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.gCardTitle)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.gCaption)
                        .foregroundStyle(GColor.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .onHover { hovering = $0 }
        .animation(GMotion.spring, value: hovering)
    }
}

// MARK: - Номер в топе

/// Карточка топа: крупная тонкая цифра за постером, как на афише.
public struct GRankCard: View {
    let rank: Int
    let image: URL?
    let title: String
    var subtitle: String? = nil
    var rating: Double? = nil
    var width: CGFloat = GSize.poster

    public init(rank: Int, image: URL?, title: String, subtitle: String? = nil, rating: Double? = nil, width: CGFloat = GSize.poster) {
        self.rank = rank
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.rating = rating
        self.width = width
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: -width * 0.16) {
            Text("\(rank)")
                .font(.system(size: width * 0.9, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.clear)
                .overlay {
                    // Контур цифры: заливка была бы тяжёлой, контур — как
                    // печать на афише.
                    Text("\(rank)")
                        .font(.system(size: width * 0.9, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            LinearGradient(colors: [GColor.textPrimary.opacity(0.9), GColor.textPrimary.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                        )
                }
                .fixedSize()
                .offset(y: width * 0.12)
            GPosterCard(image: image, title: title, subtitle: subtitle, rating: rating, width: width)
        }
    }
}
