import SwiftUI

extension EnvironmentValues {
    /// Раздел сейчас на экране. На Mac разделы живут все сразу, скрытые —
    /// просто невидимы: им не стоит крутить витрину, трейлеры и любые
    /// повторяющиеся движения.
    @Entry public var tabIsActive = true
}

/// Повторяющееся движение, которое стоит, пока раздел не на экране.
///
/// Бесконечная анимация в невидимом разделе всё равно пересчитывает
/// интерфейс каждый кадр: «дышащие» иллюстрации, блики заглушек и
/// спиннеры во всех скрытых вкладках вместе съедали четверть процессора
/// на пустом экране, и окно подтормаживало.
private struct Looping: ViewModifier {
    @Binding var running: Bool
    let animation: Animation
    @Environment(\.tabIsActive) private var active

    func body(content: Content) -> some View {
        content
            .onAppear { set(active) }
            .onDisappear { set(false) }
            .onChange(of: active) { _, now in set(now) }
    }

    private func set(_ on: Bool) {
        guard on != running else { return }
        if on {
            withAnimation(animation) { running = true }
        } else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { running = false }
        }
    }
}

public extension View {
    /// Включает `running` с повторяющейся `animation`, пока раздел на
    /// экране, и тихо выключает, когда он скрыт или ушёл с экрана.
    func looping(_ running: Binding<Bool>, _ animation: Animation) -> some View {
        modifier(Looping(running: running, animation: animation))
    }
}
