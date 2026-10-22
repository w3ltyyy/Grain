import SwiftUI

/// Движение в интерфейсе — те же пружины, что в GrainUI.
enum Motion {
    static let spring = GMotion.spring
    static let snappy = GMotion.snappy
}

/// Главная кнопка во всю ширину: «Смотреть», «Скачать». Светлая заливка —
/// видна на любом кадре.
struct AccentButtonLabel: View {
    let title: String
    var systemImage: String? = "play.fill"
    var isBusy = false
    var isDimmed = false

    var body: some View {
        HStack(spacing: 8) {
            if isBusy {
                ProgressView().controlSize(.small).tint(GColor.onPrimary)
            } else if let systemImage {
                Image(systemName: systemImage).font(.system(size: 14, weight: .bold))
            }
            Text(title)
                .contentTransition(.numericText())
        }
        .font(.system(size: 16, weight: .semibold))
        .frame(maxWidth: .infinity)
        .frame(height: GPlatform.isMac ? 44 : 52)
        .background {
            RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                .fill(GColor.primaryFill)
                .opacity(isDimmed ? 0.3 : 1)
        }
        .overlay {
            if isBusy { Shimmer().clipShape(.rect(cornerRadius: GRadius.l, style: .continuous)) }
        }
        .foregroundStyle(GColor.onPrimary)
        .animation(GMotion.spring, value: isBusy)
        .animation(GMotion.spring, value: title)
    }
}
