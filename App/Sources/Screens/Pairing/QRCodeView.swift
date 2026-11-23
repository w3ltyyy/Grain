import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// Модули QR-кода: true — тёмная клетка.
struct QRMatrix: Equatable {
    let size: Int
    let cells: [Bool]

    subscript(x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x < size && y < size && cells[y * size + x]
    }

    /// Матрица из CoreImage с высшей коррекцией ошибок (H, до 30 %): центр
    /// можно закрыть иконкой, и код всё равно читается.
    static func make(_ text: String) -> QRMatrix? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "H"
        guard let image = filter.outputImage else { return nil }
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(image, toBitmap: &pixels, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: nil)
        func dark(_ x: Int, _ y: Int) -> Bool { pixels[(y * width + x) * 4] < 128 }

        // Генератор кладёт вокруг пустое поле — обрезаем по тёмным клеткам.
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height { for x in 0..<width where dark(x, y) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        let size = maxX - minX + 1
        guard size > 20, maxY - minY + 1 == size else { return nil }
        var cells = [Bool](repeating: false, count: size * size)
        for y in 0..<size { for x in 0..<size { cells[y * size + x] = dark(minX + x, minY + y) } }
        var matrix = QRMatrix(size: size, cells: cells)
        // Строки битовой карты могут идти снизу вверх: у правильного кода
        // угловых «глаз» нет только справа внизу.
        if matrix.isFinder(at: size - 7, size - 7), !matrix.isFinder(at: 0, size - 7) {
            matrix = matrix.flippedVertically()
        }
        return matrix
    }

    private func isFinder(at x0: Int, _ y0: Int) -> Bool {
        (0..<7).allSatisfy { self[x0 + $0, y0] && self[x0 + $0, y0 + 6] && self[x0, y0 + $0] && self[x0 + 6, y0 + $0] }
            && self[x0 + 3, y0 + 3]
    }

    private func flippedVertically() -> QRMatrix {
        var cells = [Bool](repeating: false, count: size * size)
        for y in 0..<size { for x in 0..<size { cells[y * size + x] = self[x, size - 1 - y] } }
        return QRMatrix(size: size, cells: cells)
    }

    /// Клетка внутри одного из трёх угловых «глаз».
    func inFinder(_ x: Int, _ y: Int) -> Bool {
        (x < 7 && y < 7) || (x >= size - 7 && y < 7) || (x < 7 && y >= size - 7)
    }
}

/// QR-код Grain: круглые точки вместо квадратов, скруглённые «глаза» и
/// иконка в центре. При появлении точки собираются от центра к краям.
struct QRCodeView: View {
    let text: String
    var dark: Color = Color(white: 0.07)
    /// Доля ширины кода под иконку в центре.
    var logoFraction: CGFloat = 0.22

    @State private var matrix: QRMatrix?
    @State private var revealStart = Date.distantPast
    /// Идёт сборка точек. Потом часы останавливаются — код неподвижен.
    @State private var revealing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let revealDuration: TimeInterval = 1.1

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if let matrix {
                    TimelineView(.animation(paused: !revealing)) { context in
                        let progress = !revealing || reduceMotion
                            ? 1 : min(1, context.date.timeIntervalSince(revealStart) / Self.revealDuration)
                        Canvas { canvas, size in
                            draw(matrix, in: &canvas, size: size, progress: progress)
                        }
                    }
                    logo(side: side, matrix: matrix)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: text) {
            let built = await Task.detached(priority: .userInitiated) { QRMatrix.make(text) }.value
            matrix = built
            revealStart = Date()
            revealing = true
            try? await Task.sleep(for: .seconds(Self.revealDuration + 0.05))
            revealing = false
        }
        .accessibilityElement()
        .accessibilityLabel("QR-код для привязки")
    }

    private func clearRadius(_ matrix: QRMatrix) -> Int {
        Int((CGFloat(matrix.size) * logoFraction / 2).rounded(.up)) + 1
    }

    private func draw(_ matrix: QRMatrix, in canvas: inout GraphicsContext, size: CGSize, progress: Double) {
        let n = matrix.size
        let cell = size.width / CGFloat(n)
        let center = CGFloat(n - 1) / 2
        let maxDistance = center * 1.42
        let clear = clearRadius(matrix)
        let mid = n / 2

        // Точки появляются волной от центра: у каждой своя задержка по
        // расстоянию, потом короткое проявление с подрастанием.
        func appear(_ x: CGFloat, _ y: CGFloat) -> Double {
            let distance = hypot(x - center, y - center) / maxDistance
            let local = (progress - distance * 0.55) / 0.45
            return min(1, max(0, local))
        }

        for y in 0..<n {
            for x in 0..<n where matrix[x, y] && !matrix.inFinder(x, y) {
                if abs(x - mid) < clear && abs(y - mid) < clear { continue }
                let t = appear(CGFloat(x), CGFloat(y))
                guard t > 0 else { continue }
                let eased = 1 - pow(1 - t, 3)
                let diameter = cell * 0.84 * (0.4 + 0.6 * eased)
                let rect = CGRect(x: (CGFloat(x) + 0.5) * cell - diameter / 2,
                                  y: (CGFloat(y) + 0.5) * cell - diameter / 2,
                                  width: diameter, height: diameter)
                canvas.fill(Path(ellipseIn: rect), with: .color(dark.opacity(eased)))
            }
        }

        // Три «глаза» — скруглённые рамка и сердцевина.
        for (fx, fy) in [(0, 0), (n - 7, 0), (0, n - 7)] {
            let t = appear(CGFloat(fx) + 3, CGFloat(fy) + 3)
            guard t > 0 else { continue }
            let eased = 1 - pow(1 - t, 3)
            let origin = CGPoint(x: CGFloat(fx) * cell, y: CGFloat(fy) * cell)
            let outer = CGRect(origin: origin, size: CGSize(width: cell * 7, height: cell * 7))
                .insetBy(dx: cell * 0.5, dy: cell * 0.5)
            canvas.stroke(Path(roundedRect: outer, cornerRadius: cell * 2.1, style: .continuous),
                          with: .color(dark.opacity(eased)), lineWidth: cell)
            let inner = CGRect(x: origin.x + cell * 2, y: origin.y + cell * 2, width: cell * 3, height: cell * 3)
                .insetBy(dx: cell * 0.5 * (1 - eased), dy: cell * 0.5 * (1 - eased))
            canvas.fill(Path(roundedRect: inner, cornerRadius: cell * 1.0, style: .continuous),
                        with: .color(dark.opacity(eased)))
        }
    }

    private func logo(side: CGFloat, matrix: QRMatrix) -> some View {
        let size = side * logoFraction
        return Image("PairingIcon")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.23, style: .continuous))
            .padding(size * 0.08)
            .background(.white, in: .rect(cornerRadius: size * 0.3, style: .continuous))
            .scaleEffect(revealStart == .distantPast ? 0.6 : 1)
            .opacity(revealStart == .distantPast ? 0 : 1)
            .animation(.spring(response: 0.5, dampingFraction: 0.72), value: revealStart)
    }
}
