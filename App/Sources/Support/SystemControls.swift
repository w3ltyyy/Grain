import SwiftUI
import MediaPlayer
import AVFoundation

/// Яркость экрана для жеста в плеере.
@MainActor
enum Brightness {
    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
    }

    static var level: Float { Float(screen?.brightness ?? 0.5) }

    static func set(_ value: Float) {
        screen?.brightness = CGFloat(max(0, min(1, value)))
    }
}

/// Системная громкость для жеста в плеере.
///
/// Приложению напрямую менять громкость iOS не даёт; единственный
/// разрешённый путь — ползунок `MPVolumeView`. Он же, пока находится в
/// иерархии окна, подавляет системный индикатор громкости, и вместо него
/// виден свой.
@MainActor
enum SystemVolume {
    static let view: MPVolumeView = {
        let view = MPVolumeView(frame: CGRect(x: -200, y: -200, width: 10, height: 10))
        view.alpha = 0.0001
        view.isUserInteractionEnabled = false
        return view
    }()

    static var level: Float { AVAudioSession.sharedInstance().outputVolume }

    static func set(_ value: Float) {
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = max(0, min(1, value))
        slider.sendActions(for: .valueChanged)
    }
}

/// Невидимый системный регулятор громкости в иерархии плеера.
struct VolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        container.isUserInteractionEnabled = false
        container.addSubview(SystemVolume.view)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
