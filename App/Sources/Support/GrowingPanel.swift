import SwiftUI

/// Панель, вырастающая из кнопки, — замена системным листам на Mac.
///
/// Системный лист на Mac выезжает из-под заголовка окна плоской
/// простынёй, одинаково для любой кнопки. Здесь окно вырастает из того
/// места, где нажали (`panelSource`), с пружиной; всё под ним уходит назад:
/// темнеет и чуть уменьшается. Щелчок мимо или Esc — панель
/// сворачивается обратно в кнопку. На iPhone — обычный лист: там он
/// уместен и тянется пальцем.
extension View {
    /// Источник панели: отсюда она вырастает и сюда же сворачивается.
    func panelSource(_ id: String) -> some View {
        anchorPreference(key: PanelSourceKey.self, value: .bounds) { [id: $0] }
    }

    /// Панель по значению: есть значение — открыта.
    func growingPanel<Item: Identifiable, Panel: View>(
        item: Binding<Item?>,
        source: String? = nil,
        width: CGFloat,
        height: CGFloat,
        @ViewBuilder content: @escaping (Item) -> Panel
    ) -> some View {
        #if os(macOS)
        modifier(GrowingPanelHost(
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            source: source, width: width, height: height,
            panel: { item.wrappedValue.map(content) }
        ))
        #else
        sheet(item: item, content: content)
        #endif
    }

    /// Панель по флагу.
    func growingPanel<Panel: View>(
        isPresented: Binding<Bool>,
        source: String? = nil,
        width: CGFloat,
        height: CGFloat,
        @ViewBuilder content: @escaping () -> Panel
    ) -> some View {
        #if os(macOS)
        modifier(GrowingPanelHost(
            isPresented: isPresented, source: source, width: width, height: height,
            panel: { isPresented.wrappedValue ? content() : nil }
        ))
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }
}

struct PanelSourceKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Закрыть то, в чём показан экран: панель, если он в панели, иначе
/// системным `dismiss` — лист или шаг навигации.
struct DismissSurface: DynamicProperty {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.panelClose) private var panelClose

    @MainActor func callAsFunction() {
        if let panelClose { panelClose.action() } else { dismiss() }
    }
}

struct PanelCloseAction: Sendable {
    let action: @MainActor @Sendable () -> Void
    /// Выше окна панель не бывает: иначе её верх и низ обрезались бы.
    var maxHeight: CGFloat = .infinity
}

private struct PanelCloseKey: EnvironmentKey {
    static let defaultValue: PanelCloseAction? = nil
}

extension EnvironmentValues {
    /// Есть, когда экран показан в панели, — закрывает её.
    var panelClose: PanelCloseAction? {
        get { self[PanelCloseKey.self] }
        set { self[PanelCloseKey.self] = newValue }
    }
}

#if os(macOS)
private struct GrowingPanelHost<Panel: View>: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool
    let source: String?
    let width: CGFloat
    let height: CGFloat
    let panel: () -> Panel?

    func body(content: Content) -> some View {
        content
            // Всё под панелью отступает назад.
            .scaleEffect(isPresented ? 0.97 : 1)
            .allowsHitTesting(!isPresented)
            .overlayPreferenceValue(PanelSourceKey.self) { anchors in
                GeometryReader { proxy in
                    ZStack {
                        if isPresented {
                            Color.black.opacity(0.5)
                                .ignoresSafeArea()
                                .contentShape(.rect)
                                .onTapGesture { close() }
                                .transition(.opacity)
                        }
                        if isPresented, let view = panel() {
                            let size = CGSize(width: min(width, proxy.size.width - 40),
                                              height: min(height, proxy.size.height - 40))
                            view
                                .environment(\.panelClose, PanelCloseAction(action: close, maxHeight: size.height))
                                .frame(width: size.width)
                                .frame(maxHeight: size.height)
                                .fixedSize(horizontal: false, vertical: true)
                                .background(GColor.surface)
                                .clipShape(.rect(cornerRadius: GRadius.xxl, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: GRadius.xxl, style: .continuous)
                                        .strokeBorder(GColor.hairline)
                                }
                                .shadow(color: .black.opacity(0.45), radius: 40, y: 20)
                                .overlay(alignment: .topTrailing) { closeButton }
                                .background { escapeKey }
                                .transition(.asymmetric(
                                    insertion: .scale(scale: 0.12, anchor: anchor(anchors, in: proxy, panel: size))
                                        .combined(with: .opacity),
                                    removal: .scale(scale: 0.2, anchor: anchor(anchors, in: proxy, panel: size))
                                        .combined(with: .opacity)
                                ))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .animation(GMotion.grow, value: isPresented)
            .onChange(of: isPresented) { _, open in model.openPanels += open ? 1 : -1 }
            .onDisappear { if isPresented { model.openPanels -= 1 } }
    }

    private func close() {
        withAnimation(GMotion.grow) { isPresented = false }
    }

    /// Точка роста — центр кнопки-источника в координатах панели, которая
    /// стоит посередине. Нет источника — растёт из центра.
    private func anchor(_ anchors: [String: Anchor<CGRect>], in proxy: GeometryProxy, panel: CGSize) -> UnitPoint {
        guard let source, let anchor = anchors[source] else { return .center }
        let rect = proxy[anchor]
        let origin = CGPoint(x: (proxy.size.width - panel.width) / 2, y: (proxy.size.height - panel.height) / 2)
        return UnitPoint(x: (rect.midX - origin.x) / max(1, panel.width),
                         y: (rect.midY - origin.y) / max(1, panel.height))
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(GColor.textPrimary)
                .frame(width: 30, height: 30)
                .background(GColor.raised, in: .circle)
        }
        .buttonStyle(.pressable(scale: 0.9))
        .help("Закрыть (Esc)")
        .padding(14)
    }

    private var escapeKey: some View {
        Button("", action: close)
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .allowsHitTesting(false)
    }
}
#endif
