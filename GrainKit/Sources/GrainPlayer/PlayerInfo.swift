#if canImport(MobileVLCKit) || canImport(VLCKit)
import Foundation
#if canImport(MobileVLCKit)
import MobileVLCKit
#else
import VLCKit
#endif

/// Сведения о плеере для «О приложении».
public enum PlayerInfo {
    /// «3.6.0 Vetinari» → «3.6.0».
    @MainActor public static var vlcVersion: String {
        let full = VLCLibrary.shared().version as String
        return full.split(separator: " ").first.map(String.init) ?? full
    }
}
#endif
