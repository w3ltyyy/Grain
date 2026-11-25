import SwiftUI

extension Notification.Name {
    /// Только отладка: прокрутить открытый экран до отметки по высоте.
    static let debugScroll = Notification.Name("Grain.debugScroll")
    /// Только отладка: указатель на полосе перемотки, доля от нуля до единицы.
    static let debugHover = Notification.Name("Grain.debugHover")
    /// Только отладка: набрать запрос в поиске.
    static let debugSearch = Notification.Name("Grain.debugSearch")
}

extension View {
    /// Даёт отладке прокручивать ленту без рук — для снимков экрана.
    /// В релизе ничего не делает.
    func debugScrollable() -> some View {
        #if DEBUG
        modifier(DebugScroll())
        #else
        self
        #endif
    }
}

#if DEBUG
private struct DebugScroll: ViewModifier {
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onReceive(NotificationCenter.default.publisher(for: .debugScroll)) { note in
                guard let y = note.object as? Double else { return }
                position.scrollTo(y: y)
            }
    }
}
#endif
