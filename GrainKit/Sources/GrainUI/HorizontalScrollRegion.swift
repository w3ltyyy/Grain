import SwiftUI

/// Где на экране лежат полки, которые листаются вбок.
///
/// На Mac горизонтальный жест двумя пальцами — это и «назад», и прокрутка
/// полки. Приложение подписывается на рамки полок и над ними «назад» не
/// включает: раньше быстрый свайп по актёрам или «Похожему» возвращал на
/// прошлый экран.
@MainActor
public enum HorizontalScrollRegions {
    /// Рамка полки в координатах окна; `nil` — полки больше нет на экране.
    public static var report: ((UUID, CGRect?) -> Void)?
}

#if os(macOS)
private struct HorizontalScrollRegion: ViewModifier {
    @State private var id = UUID()
    @Environment(\.tabIsActive) private var tabIsActive

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                HorizontalScrollRegions.report?(id, tabIsActive ? frame : nil)
            }
            // Скрытая вкладка на Mac остаётся в разметке — её полки не
            // должны мешать «назад» в открытой.
            .onChange(of: tabIsActive) { _, active in
                if !active { HorizontalScrollRegions.report?(id, nil) }
            }
            .onDisappear { HorizontalScrollRegions.report?(id, nil) }
    }
}
#endif

public extension View {
    /// Полка листается вбок: жест над ней — её, а не «назад».
    func horizontalScrollRegion() -> some View {
        #if os(macOS)
        modifier(HorizontalScrollRegion())
        #else
        self
        #endif
    }
}
