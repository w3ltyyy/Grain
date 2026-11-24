import SwiftUI

// MARK: - Переключатель

/// Свой переключатель вместо системного тумблера: тоньше, с ровной
/// пружиной и цветом акцента. Остаётся `Toggle` — с доступностью и
/// клавиатурой.
public struct GSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        GSwitch(configuration: configuration)
    }
}

private struct GSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    private var width: CGFloat { GPlatform.isMac ? 34 : 44 }
    private var height: CGFloat { GPlatform.isMac ? 20 : 26 }

    var body: some View {
        HStack(spacing: GSpace.m) {
            configuration.label
            Spacer(minLength: GSpace.s)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? AnyShapeStyle(GColor.accent) : AnyShapeStyle(GColor.raised))
                    .overlay { Capsule().strokeBorder(configuration.isOn ? .clear : GColor.hairlineStrong) }
                Circle()
                    .fill(configuration.isOn ? GColor.onAccent : GColor.textSecondary)
                    .padding(3)
                    .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            }
            .frame(width: width, height: height)
            .animation(GMotion.snappy, value: configuration.isOn)
        }
        .contentShape(.rect)
        .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
        .opacity(isEnabled ? 1 : 0.4)
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? "Включено" : "Выключено")
    }
}

public extension ToggleStyle where Self == GSwitchStyle {
    static var grain: GSwitchStyle { GSwitchStyle() }
}

// MARK: - Сегменты

/// Сегменты в духе Linear: тонкая рамка, выбранный сегмент — светлее, без
/// цвета. Подсветка переезжает, а не перескакивает.
public struct GSegmented<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var symbol: ((Option) -> String?)? = nil
    @Namespace private var pill

    public init(
        _ options: [Option],
        selection: Binding<Option>,
        title: @escaping (Option) -> String,
        symbol: ((Option) -> String?)? = nil
    ) {
        self.options = options
        self._selection = selection
        self.title = title
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    withAnimation(GMotion.spring) { selection = option }
                } label: {
                    HStack(spacing: 5) {
                        if let name = symbol?(option) {
                            Image(systemName: name).font(.system(size: 11, weight: .semibold))
                        }
                        Text(title(option))
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundStyle(selected ? GColor.textPrimary : GColor.textSecondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background {
                        if selected {
                            Capsule()
                                .fill(GColor.raised)
                                .overlay { Capsule().strokeBorder(GColor.hairlineStrong) }
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(GColor.surface, in: .capsule)
        .overlay { Capsule().strokeBorder(GColor.hairline) }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

// MARK: - Чип

/// Чип фильтра или тега: выбранный — светлая заливка, остальные — графит.
public struct GChip: View {
    let title: String
    var symbol: String? = nil
    var isSelected = false
    var count: Int? = nil
    let action: () -> Void

    public init(_ title: String, symbol: String? = nil, isSelected: Bool = false, count: Int? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isSelected = isSelected
        self.count = count
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
                Text(title).font(.system(size: 14, weight: .semibold))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isSelected ? GColor.onPrimary.opacity(0.6) : GColor.textTertiary)
                }
            }
            .foregroundStyle(isSelected ? GColor.onPrimary : GColor.textPrimary)
            .padding(.horizontal, 15)
            .frame(minHeight: GPlatform.isMac ? 32 : 36)
            // Без рамки: выбранный — светлый, остальные — плотный графит.
            .background(isSelected ? AnyShapeStyle(GColor.primaryFill) : AnyShapeStyle(GColor.raised), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .animation(GMotion.snappy, value: isSelected)
    }
}

// MARK: - Слайдер

/// Слайдер: тонкая дорожка, на наведении и перетаскивании — толще и с
/// ручкой. Громкость, шкала плеера, размер субтитров.
public struct GSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var active = false
    @State private var hovering = false

    public init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self._value = value
        self.range = range
        self.step = step
        self.onEditingChanged = onEditingChanged
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let span = range.upperBound - range.lowerBound
            let fraction = span > 0 ? (value - range.lowerBound) / span : 0
            let thick = active || hovering
            ZStack(alignment: .leading) {
                Capsule().fill(GColor.hairlineStrong)
                    .frame(height: thick ? 6 : 4)
                Capsule().fill(GColor.accent)
                    .frame(width: max(0, width * fraction), height: thick ? 6 : 4)
                Circle()
                    .fill(.white)
                    .frame(width: thick ? 16 : 12, height: thick ? 16 : 12)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .offset(x: max(0, min(width, width * fraction)) - (thick ? 8 : 6))
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !active { active = true; onEditingChanged(true) }
                        let x = max(0, min(width, drag.location.x))
                        var next = range.lowerBound + span * x / max(1, width)
                        if let step { next = (next / step).rounded() * step }
                        value = min(range.upperBound, max(range.lowerBound, next))
                    }
                    .onEnded { _ in
                        active = false
                        onEditingChanged(false)
                    }
            )
            .onHover { hovering = $0 }
            .animation(GMotion.snappy, value: thick)
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityValue("\(Int(value))")
        .accessibilityAdjustableAction { direction in
            let delta = step ?? (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: value = min(range.upperBound, value + delta)
            case .decrement: value = max(range.lowerBound, value - delta)
            @unknown default: break
            }
        }
    }
}

// MARK: - Поле ввода

/// Поле ввода: графитовая подложка, тонкая рамка, в фокусе — светлее.
/// Значок слева, крестик справа, когда есть что стереть.
public struct GTextField: View {
    let placeholder: String
    @Binding var text: String
    var symbol: String? = nil
    var autofocus = false
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    public init(_ placeholder: String, text: Binding<String>, symbol: String? = nil, autofocus: Bool = false,
                onSubmit: @escaping () -> Void = {}) {
        self.placeholder = placeholder
        self._text = text
        self.symbol = symbol
        self.autofocus = autofocus
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: GSpace.s) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(focused ? GColor.textPrimary : GColor.textTertiary)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.gBody)
                #if os(iOS)
                .submitLabel(.search)
                #endif
                .focused($focused)
                .onSubmit(onSubmit)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(GColor.textTertiary)
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.horizontal, GSpace.m)
        .frame(height: GPlatform.isMac ? 38 : 44)
        .background(GColor.surface, in: .rect(cornerRadius: GRadius.m, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                .strokeBorder(focused ? GColor.hairlineStrong : GColor.hairline, lineWidth: focused ? 1.5 : 1)
        }
        .animation(GMotion.fade, value: focused)
        .animation(GMotion.snappy, value: text.isEmpty)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .task {
            guard autofocus else { return }
            // Сразу после появления фокус не встаёт — экран ещё въезжает.
            try? await Task.sleep(for: .milliseconds(350))
            focused = true
        }
    }
}

/// Поиск — поле с лупой и подсказкой клавиши на Mac.
public struct GSearchField: View {
    let placeholder: String
    @Binding var text: String
    var autofocus = false
    var onSubmit: () -> Void = {}

    public init(_ placeholder: String, text: Binding<String>, autofocus: Bool = false, onSubmit: @escaping () -> Void = {}) {
        self.placeholder = placeholder
        self._text = text
        self.autofocus = autofocus
        self.onSubmit = onSubmit
    }

    public var body: some View {
        GTextField(placeholder, text: $text, symbol: "magnifyingglass", autofocus: autofocus, onSubmit: onSubmit)
            .overlay(alignment: .trailing) {
                if GPlatform.isMac, text.isEmpty {
                    Text("⌘F")
                        .font(.system(size: 11, weight: .medium).monospaced())
                        .foregroundStyle(GColor.textTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(GColor.hairlineStrong) }
                        .padding(.trailing, GSpace.m)
                        .allowsHitTesting(false)
                }
            }
    }
}
