import SwiftUI
import GrainUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Панель навигации iPhone. На Mac у окна своя панель, и эти настройки
/// к ней не относятся — модификаторы там ничего не делают.
extension View {
    /// Заголовок в одну строку, по центру панели.
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Прозрачная панель над картинкой.
    func clearNavigationBar() -> some View {
        #if os(iOS)
        toolbarBackground(.hidden, for: .navigationBar)
        #else
        // На Mac — прозрачная панель окна поверх кадра и без заголовка.
        toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .toolbar(removing: .title)
        #endif
    }

    /// Без панели вовсе — экран рисует свою шапку.
    func hiddenNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .toolbar(removing: .title)
        #endif
    }

    /// Карточка вырастает из постера. На Mac системного зума нет, а стек
    /// навигации меняет экраны мгновенно — там экран всплывает из глубины.
    func zoomTransition(from source: String, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
        navigationTransition(.zoom(sourceID: source, in: namespace))
        #else
        self
        #endif
    }

    /// Экран стека на Mac не возникает из ниоткуда: поднимается из глубины —
    /// чуть меньше и ниже, мягкой пружиной. На iPhone переход системный.
    func riseIn() -> some View {
        #if os(macOS)
        modifier(RiseIn())
        #else
        self
        #endif
    }

    /// Спрятать панель вкладок, пока `hidden`; иначе решает экран глубже.
    /// `tabBarVisible(true)` перебил бы его: карточка с ним показывала
    /// панель поверх экрана подготовки.
    func tabBarHidden(_ hidden: Bool) -> some View {
        #if os(iOS)
        toolbar(hidden ? .hidden : .automatic, for: .tabBar)
        #else
        self
        #endif
    }

    /// Панель вкладок iPhone. На Mac вкладок нет — своя панель внизу окна.
    func tabBarVisible(_ visible: Bool) -> some View {
        #if os(iOS)
        toolbar(visible ? .visible : .hidden, for: .tabBar)
        #else
        self
        #endif
    }

    /// Поле для адреса: без автозамены и заглавных букв.
    func urlEntry() -> some View {
        #if os(iOS)
        keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}

/// Ширина колонки текста и кнопок: на телефоне — весь экран, на Mac —
/// столько, сколько удобно читать.
enum ReadableWidth {
    #if os(iOS)
    static let column: CGFloat = .infinity
    #else
    static let column: CGFloat = 760
    #endif
}

/// Лист на Mac: смахнуть вниз нечем, поэтому крестик в углу и Esc, и
/// размер под окно, а не под телефон. На iPhone ничего не меняет.
private struct ClosableSheet: ViewModifier {
    let width: CGFloat
    let height: CGFloat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.panelClose) private var panelClose

    func body(content: Content) -> some View {
        #if os(macOS)
        if let panelClose {
            // В панели, вырастающей из кнопки: крестик и Esc — у неё, здесь
            // только высота (панель подстраивается под неё с анимацией).
            content.frame(height: min(height, panelClose.maxHeight))
        } else {
            sheetBody(content)
        }
        #else
        content
        #endif
    }

    #if os(macOS)
    private func sheetBody(_ content: Content) -> some View {
        content
            .frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(.quaternary, in: .circle)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Закрыть (Esc)")
                .padding(14)
            }
    }
    #endif
}

extension View {
    func closableSheet(width: CGFloat = 560, height: CGFloat = 680) -> some View {
        modifier(ClosableSheet(width: width, height: height))
    }
}

/// Сетка постеров: на телефоне три-четыре в ряд, на Mac — крупнее, чтобы
/// на большом окне не было десятка мелких.
enum PosterGrid {
    #if os(iOS)
    static let columns = [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 12, alignment: .top)]
    #else
    static let columns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 18, alignment: .top)]
    #endif
}

/// Где приложение хранит своё: историю, загрузки, кэш движка. На iPhone
/// Application Support и так принадлежит только Grain, а на Mac без
/// песочницы он общий для всех программ — там своя папка `Grain`.
enum AppFolder {
    static let root: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if os(iOS)
        return support
        #else
        // Отладочная сборка живёт в своей папке: историю, загрузки и движок
        // установленного Grain она не трогает.
        #if DEBUG
        let folder = "Grain Debug"
        #else
        let folder = "Grain"
        #endif
        let url = support.appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
        #endif
    }()
}

#if os(macOS)
private struct RiseIn: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.965, anchor: .top)
            .offset(y: shown ? 0 : 18)
            .opacity(shown ? 1 : 0)
            .onAppear {
                guard !shown else { return }
                withAnimation(GMotion.cinematic) { shown = true }
            }
    }
}
#endif

extension EnvironmentValues {
    /// Экран открыт в отдельном листе.
    @Entry var isInSheet = false
}
