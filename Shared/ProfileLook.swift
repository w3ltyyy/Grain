import SwiftUI

/// Внешность зрителя: рисунок, два цвета и эмодзи.
///
/// Общий код с виджетом. Картинок нет — всё рисуется, поэтому аватар одинаков
/// на любом устройстве и ничего не весит при синхронизации.
struct ProfileLook: Codable, Hashable, Sendable {
    var emoji: String
    var pattern: Int
    var color: Int

    static let emojis = [
        "🍿", "🎬", "🦊", "🐼", "👻", "🤖", "👽", "🐸", "🐙", "🦖", "🐱", "🐶",
        "🐵", "🐯", "🐨", "🦉", "🐧", "🦄", "🦁", "🐰", "🐻", "🐮", "🦈", "🐢",
        "😎", "🤠", "🥷", "🧙", "🦸", "🧛", "🤡", "😺", "🌵", "🌙", "⭐️", "🔥",
        "🍕", "🍩", "🍒", "🥑", "🍉", "🌮", "🚀", "🎸", "🎮", "🎩", "🛸", "🏄",
    ]

    /// Фон и рисунок поверх: плотные цвета, без переливов.
    static let colors: [(ground: Color, ink: Color)] = [
        (Color(red: 0.36, green: 0.42, blue: 0.96), Color(red: 0.47, green: 0.53, blue: 1.00)),
        (Color(red: 0.95, green: 0.42, blue: 0.33), Color(red: 1.00, green: 0.54, blue: 0.42)),
        (Color(red: 0.20, green: 0.66, blue: 0.47), Color(red: 0.30, green: 0.76, blue: 0.56)),
        (Color(red: 0.93, green: 0.66, blue: 0.18), Color(red: 0.99, green: 0.76, blue: 0.32)),
        (Color(red: 0.60, green: 0.36, blue: 0.86), Color(red: 0.70, green: 0.48, blue: 0.94)),
        (Color(red: 0.14, green: 0.62, blue: 0.74), Color(red: 0.24, green: 0.72, blue: 0.83)),
        (Color(red: 0.90, green: 0.36, blue: 0.58), Color(red: 0.97, green: 0.50, blue: 0.69)),
        (Color(red: 0.25, green: 0.27, blue: 0.33), Color(red: 0.34, green: 0.36, blue: 0.43)),
        (Color(red: 0.55, green: 0.71, blue: 0.22), Color(red: 0.65, green: 0.80, blue: 0.34)),
        (Color(red: 0.72, green: 0.48, blue: 0.34), Color(red: 0.81, green: 0.59, blue: 0.45)),
    ]

    static let patternCount = 8

    var ground: Color { Self.colors[abs(color) % Self.colors.count].ground }
    var ink: Color { Self.colors[abs(color) % Self.colors.count].ink }

    /// Случайная внешность, не похожая на уже занятые.
    static func random(avoiding used: [ProfileLook] = []) -> ProfileLook {
        let emoji = emojis.filter { candidate in !used.contains { $0.emoji == candidate } }.randomElement() ?? emojis[0]
        let free = colors.indices.filter { index in !used.contains { $0.color == index } }
        return ProfileLook(
            emoji: emoji, pattern: .random(in: 0..<patternCount),
            color: free.randomElement() ?? .random(in: colors.indices)
        )
    }

    /// Внешность зрителя, у которого её ещё нет: одна и та же на всех
    /// устройствах, потому что выводится из его номера.
    static func generated(from seed: String) -> ProfileLook {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return ProfileLook(
            emoji: emojis[Int(hash % UInt64(emojis.count))],
            pattern: Int((hash >> 16) % UInt64(patternCount)),
            color: Int((hash >> 32) % UInt64(colors.count))
        )
    }
}

/// Аватар: рисунок на цвете и эмодзи. Форму задаёт тот, кто показывает.
struct ProfileLookView: View {
    let look: ProfileLook
    let size: CGFloat

    var body: some View {
        Canvas { context, canvas in
            context.fill(Path(CGRect(origin: .zero, size: canvas)), with: .color(look.ground))
            Self.draw(look.pattern, ink: look.ink, in: &context, size: canvas)
        }
        .overlay {
            Text(look.emoji)
                .font(.system(size: size * 0.52))
                .minimumScaleFactor(0.5)
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private static func draw(_ pattern: Int, ink: Color, in context: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height
        let shading = GraphicsContext.Shading.color(ink)
        switch abs(pattern) % ProfileLook.patternCount {
        case 0: // лучи
            for index in stride(from: 0, to: 12, by: 2) {
                var path = Path()
                let a = Double(index) / 12 * 2 * .pi, b = Double(index + 1) / 12 * 2 * .pi
                path.move(to: CGPoint(x: w / 2, y: h / 2))
                path.addLine(to: CGPoint(x: w / 2 + cos(a) * w, y: h / 2 + sin(a) * h))
                path.addLine(to: CGPoint(x: w / 2 + cos(b) * w, y: h / 2 + sin(b) * h))
                path.closeSubpath()
                context.fill(path, with: shading)
            }
        case 1: // кольца
            for radius in [0.46, 0.3] {
                let side = w * radius * 2
                let rect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
                context.stroke(Path(ellipseIn: rect), with: shading, lineWidth: w * 0.07)
            }
        case 2: // полосы
            var rotated = context
            rotated.translateBy(x: w / 2, y: h / 2)
            rotated.rotate(by: .degrees(-35))
            for index in -4...4 where index.isMultiple(of: 2) {
                rotated.fill(Path(CGRect(x: -w, y: CGFloat(index) * h * 0.13, width: w * 2, height: h * 0.13)), with: shading)
            }
        case 3: // горох
            for row in 0..<5 {
                for column in 0..<5 {
                    let shift: CGFloat = row.isMultiple(of: 2) ? 0 : 0.125
                    let d = w * 0.1
                    let x = (CGFloat(column) * 0.25 + shift) * w - d / 2, y = CGFloat(row) * 0.25 * h - d / 2
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: shading)
                }
            }
        case 4: // закат
            context.fill(Path(ellipseIn: CGRect(x: w * 0.2, y: h * 0.14, width: w * 0.6, height: h * 0.6)), with: shading)
            for index in 0..<4 {
                let y = h * (0.62 + CGFloat(index) * 0.1)
                context.fill(Path(CGRect(x: 0, y: y, width: w, height: h * 0.045)), with: shading)
            }
        case 5: // волны
            for index in 0..<4 {
                var path = Path()
                let base = h * (0.3 + CGFloat(index) * 0.2)
                path.move(to: CGPoint(x: 0, y: base))
                for step in 0...24 {
                    let x = CGFloat(step) / 24 * w
                    path.addLine(to: CGPoint(x: x, y: base + sin(Double(step) / 24 * 4 * .pi + Double(index)) * h * 0.04))
                }
                context.stroke(path, with: shading, style: StrokeStyle(lineWidth: h * 0.06, lineCap: .round))
            }
        case 6: // холмы
            context.fill(Path(ellipseIn: CGRect(x: -w * 0.3, y: h * 0.55, width: w * 0.95, height: h * 0.9)), with: shading)
            context.fill(Path(ellipseIn: CGRect(x: w * 0.4, y: h * 0.66, width: w * 0.9, height: h * 0.8)), with: shading)
            context.fill(Path(ellipseIn: CGRect(x: w * 0.64, y: h * 0.12, width: w * 0.2, height: h * 0.2)), with: shading)
        default: // половина
            var path = Path()
            path.move(to: CGPoint(x: 0, y: h))
            path.addLine(to: CGPoint(x: w, y: 0))
            path.addLine(to: CGPoint(x: w, y: h))
            path.closeSubpath()
            context.fill(path, with: shading)
        }
    }
}
