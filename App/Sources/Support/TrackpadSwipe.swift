#if os(macOS)
import SwiftUI
import AppKit

extension Notification.Name {
    /// Смахнули двумя пальцами вправо — назад в открытом разделе.
    static let swipeBack = Notification.Name("Grain.swipeBack")
}

/// Область, которая листается двумя пальцами по трекпаду: влево —
/// следующее, вправо — предыдущее, как фото в «Просмотре».
///
/// SwiftUI на Mac горизонтальный жест не отдаёт, а представление AppKit
/// под витриной ломало её отрисовку — кадр становился чёрным. Поэтому
/// область только сообщает свою рамку, а событие ловит общий обработчик
/// окна. Свой жест область забирает целиком, вместе с инерцией, — иначе
/// тот же жест сработал бы и как «назад».
private struct TrackpadSwipeRegion: ViewModifier {
    let enabled: Bool
    let onSwipe: (_ forward: Bool) -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                SwipeRouter.shared.update(id, frame: frame, enabled: enabled, onSwipe: onSwipe)
            }
            .onChange(of: enabled) { _, now in SwipeRouter.shared.setEnabled(id, now) }
            .onAppear { SwipeRouter.shared.install() }
            .onDisappear { SwipeRouter.shared.remove(id) }
    }
}

extension View {
    func trackpadSwipe(enabled: Bool = true, _ onSwipe: @escaping (_ forward: Bool) -> Void) -> some View {
        modifier(TrackpadSwipeRegion(enabled: enabled, onSwipe: onSwipe))
    }
}

/// Один обработчик жестов на окно: листание областей и «назад».
@MainActor
final class SwipeRouter {
    static let shared = SwipeRouter()

    private struct Region {
        var frame: CGRect
        var enabled: Bool
        var onSwipe: (Bool) -> Void
    }

    private var regions: [UUID: Region] = [:]
    /// Полки, которые листаются вбок: над ними жест — их, а не «назад».
    private var shelves: [UUID: CGRect] = [:]
    private var monitor: Any?
    /// Чей сейчас жест: области, «назад» или ничей.
    private enum Owner { case region(UUID), back, none }
    private var owner = Owner.none
    private var gesture = SwipeAccumulator(threshold: 55)

    func update(_ id: UUID, frame: CGRect, enabled: Bool, onSwipe: @escaping (Bool) -> Void) {
        regions[id] = Region(frame: frame, enabled: enabled, onSwipe: onSwipe)
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) { regions[id]?.enabled = enabled }
    func remove(_ id: UUID) { regions[id] = nil }

    func install() {
        guard monitor == nil else { return }
        HorizontalScrollRegions.report = { [weak self] id, frame in self?.shelves[id] = frame }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return consumed ? nil : event
        }
    }

    /// Забрать ли событие себе.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, let window = event.window else { return false }
        if SwipeAccumulator.begins(event) {
            owner = whose(event, in: window)
            gesture = SwipeAccumulator(threshold: { if case .back = owner { 90 } else { 55 } }())
        }
        switch owner {
        case .none:
            return false
        case .region(let id):
            switch gesture.feed(event) {
            case .pass: return false
            case .consume: return true
            case .fire(let forward):
                regions[id]?.onSwipe(forward)
                return true
            }
        case .back:
            // Ленту и окно жест «назад» не трогает — событие идёт дальше.
            if case .fire(let forward) = gesture.feed(event), !forward {
                NotificationCenter.default.post(name: .swipeBack, object: nil)
            }
            return false
        }
    }

    private func whose(_ event: NSEvent, in window: NSWindow) -> Owner {
        guard window.attachedSheet == nil, let content = window.contentView else { return .none }
        // Глобальные координаты SwiftUI — от верхнего левого угла окна.
        let point = event.locationInWindow
        let flipped = CGPoint(x: point.x, y: content.bounds.height - point.y)
        if let hit = regions.first(where: { $0.value.enabled && $0.value.frame.contains(flipped) }) {
            return .region(hit.key)
        }
        // Полки сами сообщают свои рамки: горизонтальный ScrollView SwiftUI
        // проверка по NSScrollView находила не всегда, и быстрый свайп по
        // актёрам срабатывал как «назад».
        if shelves.values.contains(where: { $0.contains(flipped) }) { return .none }
        return Self.overHorizontalScroll(point, in: content) ? .none : .back
    }

    /// Под пальцами — то, что само листается вбок.
    private static func overHorizontalScroll(_ point: CGPoint, in content: NSView) -> Bool {
        var view = content.hitTest(content.convert(point, from: nil))
        while let current = view {
            if let scroll = current as? NSScrollView,
               let document = scroll.documentView,
               document.frame.width > scroll.contentSize.width + 1 {
                return true
            }
            view = current.superview
        }
        return false
    }
}

/// Считает горизонтальный жест двумя пальцами: один жест — одно
/// срабатывание, инерция после него поглощается.
struct SwipeAccumulator {
    enum Outcome { case pass, consume, fire(forward: Bool) }

    let threshold: CGFloat
    private var total: CGFloat = 0
    private var fired = false
    private var decided = false
    private var horizontal = false

    init(threshold: CGFloat) { self.threshold = threshold }

    /// Идёт горизонтальный жест (вместе с его инерцией).
    var isTracking: Bool { horizontal }

    static func begins(_ event: NSEvent) -> Bool {
        event.phase == .began || event.phase == .mayBegin
    }

    mutating func reset() {
        total = 0
        fired = false
        decided = false
        horizontal = false
    }

    mutating func feed(_ event: NSEvent) -> Outcome {
        // Колесо мыши без фаз — не жест трекпада.
        guard event.hasPreciseScrollingDeltas else { return .pass }
        if Self.begins(event) { reset() }
        if event.momentumPhase != [] { return horizontal ? .consume : .pass }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        if !decided, abs(dx) + abs(dy) > 2 {
            // Направление решают первые движения: вертикальная прокрутка
            // ленты остаётся ленте.
            decided = true
            horizontal = abs(dx) > abs(dy) * 1.4
        }
        guard horizontal else { return .pass }
        total += dx
        if !fired, abs(total) > threshold {
            fired = true
            // Пальцы влево (dx < 0 при естественной прокрутке) — следующее.
            return .fire(forward: total < 0)
        }
        return .consume
    }
}

#endif

import SwiftUI

/// Раздел возвращается на шаг по смахиванию двумя пальцами вправо — только
/// тот, что на экране. На iPhone для этого есть свой жест от края.
private struct PopsOnSwipeBack: ViewModifier {
    let perform: () -> Void
    @Environment(\.tabIsActive) private var active

    func body(content: Content) -> some View {
        #if os(macOS)
        content.onReceive(NotificationCenter.default.publisher(for: .swipeBack)) { _ in
            if active { perform() }
        }
        #else
        content
        #endif
    }
}

extension View {
    func popsOnSwipeBack(_ perform: @escaping () -> Void) -> some View {
        modifier(PopsOnSwipeBack(perform: perform))
    }
}
