import SwiftUI
import GrainPlayer

/// Навигация внизу окна — плавающая стеклянная панель вместо боковой.
///
/// У каждого раздела — значок и подпись, ширина панели не меняется, и при
/// переключении едет только светлая «пилюля» под выбранным разделом:
/// раньше вместе с ней появлялась подпись и менялась ширина всей панели, и
/// движение выходило дёрганым. Справа — то, что сейчас играет: щелчок
/// разворачивает плеер. Окно целиком отдано кадрам, а панель не мешает
/// ни ленте, ни карточке.
struct MacDock: View {
    @Environment(AppModel.self) private var model
    @Namespace private var pill

    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let symbol: String
    }

    private var items: [Item] {
        var list = [
            Item(id: "home", title: String(localized: "Главная"), symbol: "play.rectangle.on.rectangle"),
            Item(id: "search", title: String(localized: "Поиск"), symbol: "magnifyingglass"),
            Item(id: "profile", title: String(localized: "Профиль"), symbol: "person.crop.circle"),
        ]
        // Раздел появляется с первой загрузкой.
        if model.showsDownloadsTab {
            list.insert(Item(id: "downloads", title: String(localized: "Загрузки"), symbol: "arrow.down.circle"), at: 2)
        }
        return list
    }

    var body: some View {
        HStack(spacing: GSpace.xs) {
            wordmark
                .padding(.leading, GSpace.m)
                .padding(.trailing, GSpace.s)
            ForEach(items) { item in
                DockButton(item: item, selected: model.selectedTab == item.id, pill: pill,
                           badge: item.id == "downloads" ? model.downloads.activeCount : 0) {
                    select(item.id)
                }
            }
            Rectangle()
                .fill(GColor.hairlineStrong)
                .frame(width: 1, height: 22)
                .padding(.horizontal, GSpace.xs)
            DockButton(item: Item(id: "settings", title: String(localized: "Настройки"), symbol: "gearshape"),
                       selected: model.selectedTab == "settings", pill: pill, iconOnly: true) {
                select("settings")
            }
            if model.player.isActive, model.player.mode != .full {
                nowPlaying
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.8, anchor: .leading).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .padding(GSpace.xs + 1)
        .background {
            // Тёмная плотная панель: кадр под ней лишь угадывается, а
            // подписи читаются на любом постере.
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay { Capsule().fill(Color.black.opacity(0.62)) }
                .environment(\.colorScheme, .dark)
        }
        .overlay { Capsule().strokeBorder(GColor.hairlineStrong) }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        // Панель — тёмный предмет поверх кадра и в светлой теме: подписи
        // на ней тоже светлые.
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: model.selectedTab)
        .animation(GMotion.spring, value: model.player.isActive)
        .animation(GMotion.spring, value: items)
    }

    private func select(_ tab: String) {
        guard model.selectedTab != tab else { return }
        model.selectedTab = tab
    }

    private var wordmark: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("Grain")
                .font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundStyle(GColor.textPrimary)
            Circle()
                .fill(GColor.accent)
                .frame(width: 4, height: 4)
        }
    }

    /// Что играет: живые полоски и название. Щелчок — плеер во всё окно.
    @ViewBuilder
    private var nowPlaying: some View {
        if let request = model.player.request {
            Button { model.player.expand() } label: {
                HStack(spacing: GSpace.s) {
                    Image(systemName: model.player.video.status == .playing ? "waveform" : "pause.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .symbolEffect(.variableColor.iterative, isActive: model.player.video.status == .playing)
                        .frame(width: 16)
                    Text(request.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 160, alignment: .leading)
                }
                .foregroundStyle(GColor.textPrimary)
                .padding(.horizontal, GSpace.m)
                .frame(height: 34)
                .background(GColor.raised, in: .capsule)
                .overlay { Capsule().strokeBorder(GColor.hairline) }
            }
            .buttonStyle(.pressable(scale: 0.95))
            .help("Вернуться к фильму")
        }
    }
}

/// Кнопка панели: значок и подпись. Под выбранной — светлая пилюля,
/// общая для всех кнопок: она переезжает, а не появляется заново.
private struct DockButton: View {
    let item: MacDock.Item
    let selected: Bool
    let pill: Namespace.ID
    var badge = 0
    var iconOnly = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: item.symbol)
                    .font(.system(size: 13, weight: .semibold))
                if !iconOnly {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .fixedSize()
                }
            }
            .foregroundStyle(selected ? GColor.onPrimary : hovering ? GColor.textPrimary : GColor.textSecondary)
            .padding(.horizontal, iconOnly ? 10 : 13)
            .frame(height: 32)
            .background {
                if selected {
                    Capsule()
                        .fill(GColor.primaryFill)
                        .matchedGeometryEffect(id: "pill", in: pill)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                } else if hovering {
                    Capsule()
                        .fill(GColor.textPrimary.opacity(0.08))
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(GColor.onPrimary)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(GColor.primaryFill, in: .circle)
                        .offset(x: 3, y: -3)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable(scale: 0.95))
        .onHover { hovering = $0 }
        .animation(GMotion.fade, value: hovering)
        // Цвет подписи меняется вместе с пилюлей, а не раньше неё.
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: selected)
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
