#if os(macOS)
import Foundation
import IOKit.pwr_mgt

/// Не даёт экрану Mac погаснуть и заставке включиться, пока идёт фильм.
///
/// VLC, в отличие от системного AVPlayer, сам этого не делает: без запрета
/// через несколько минут без движения мыши включалась заставка или гас
/// экран — посреди сцены. Запрет держится только во время воспроизведения:
/// на паузе, после титров и при закрытии плеера Mac снова ведёт себя как
/// обычно. То же, что делает `caffeinate -d`.
@MainActor
final class DisplayAwake {
    private var assertion: IOPMAssertionID = 0
    private var held = false

    func set(_ awake: Bool) {
        guard awake != held else { return }
        if awake {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Grain is playing a video" as CFString,
                &assertion
            )
            held = result == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            assertion = 0
            held = false
        }
    }

    isolated deinit {
        if held { IOPMAssertionRelease(assertion) }
    }
}
#endif
