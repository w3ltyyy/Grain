import SwiftUI
import GrainMetadata

/// Ввод PIN: четыре точки и крупные цифры. На Mac — ещё и с клавиатуры.
struct PINPad: View {
    let title: LocalizedStringKey
    var message: String? = nil
    var disabled = false
    /// `false` — PIN неверный: точки дрожат и очищаются.
    let submit: (String) -> Bool

    @State private var entered = ""
    @State private var ahead = ""
    @State private var shakes = 0
    @FocusState private var focused: Bool

    private var key: CGFloat { GPlatform.isMac ? 62 : 74 }

    var body: some View {
        VStack(spacing: GSpace.xl) {
            VStack(spacing: GSpace.l) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(GColor.textPrimary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 18) {
                    ForEach(0..<ParentalLock.length, id: \.self) { index in
                        Circle()
                            .fill(index < entered.count ? GColor.textPrimary : GColor.textPrimary.opacity(0.16))
                            .frame(width: 16, height: 16)
                            .scaleEffect(index < entered.count ? 1 : 0.85)
                    }
                }
                .modifier(Shake(amount: CGFloat(shakes)))
                .animation(GMotion.snappy, value: entered)
                Text(message ?? " ")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(GColor.warning)
                    .multilineTextAlignment(.center)
                    .opacity(message == nil ? 0 : 1)
            }
            VStack(spacing: GSpace.m) {
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                    HStack(spacing: GSpace.l) { ForEach(row, id: \.self) { digit($0) } }
                }
                HStack(spacing: GSpace.l) {
                    Color.clear.frame(width: key, height: key)
                    digit("0")
                    Button { erase() } label: {
                        Image(systemName: "delete.left.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(GColor.textSecondary)
                            .frame(width: key, height: key)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.pressable(scale: 0.9))
                    .accessibilityLabel("Стереть")
                    .opacity(entered.isEmpty ? 0 : 1)
                }
            }
            .disabled(disabled)
            .opacity(disabled ? 0.4 : 1)
        }
        .padding(GSpace.xl)
        .frame(maxWidth: .infinity)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(characters: .decimalDigits) { press in
            type(press.characters)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            erase()
            return .handled
        }
        .onAppear { focused = true }
        .sensoryFeedback(.impact(weight: .light), trigger: entered.count) { $1 > $0 }
        .sensoryFeedback(.error, trigger: shakes)
    }

    private func digit(_ value: String) -> some View {
        Button { type(value) } label: {
            Text(verbatim: value)
                .font(.system(size: 28, weight: .semibold).monospacedDigit())
                .foregroundStyle(GColor.textPrimary)
                .frame(width: key, height: key)
                .background(GColor.raised, in: .circle)
        }
        .buttonStyle(.pressable(scale: 0.9))
    }

    private func type(_ value: String) {
        guard !disabled else { return }
        // Печатают быстро: цифры следующего ввода не теряются.
        guard entered.count < ParentalLock.length else { return ahead += value }
        entered += value
        guard entered.count == ParentalLock.length else { return }
        let pin = entered
        Task {
            // Последняя точка успевает заполниться.
            try? await Task.sleep(for: .milliseconds(160))
            let accepted = submit(pin)
            if !accepted { withAnimation(.linear(duration: 0.38)) { shakes += 1 } }
            let typed = accepted ? ahead : ""
            ahead = ""
            entered = ""
            typed.forEach { type(String($0)) }
        }
    }

    private func erase() {
        if !entered.isEmpty { entered.removeLast() }
    }

    private struct Shake: GeometryEffect {
        var amount: CGFloat
        var animatableData: CGFloat {
            get { amount }
            set { amount = newValue }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(translationX: 12 * sin(amount * .pi * 6), y: 0))
        }
    }
}

/// Спрашивает PIN взрослых.
struct PINGate: View {
    var title: LocalizedStringKey = "Введите PIN"
    let onUnlock: () -> Void

    @Environment(AppModel.self) private var model
    @State private var message: String?
    @State private var resetting = false
    @State private var now = Date()

    private var lock: ParentalLock { model.guardian }

    var body: some View {
        if resetting {
            PINSetup { onUnlock() }
        } else {
            VStack(spacing: 0) {
                PINPad(title: title, message: blockedMessage ?? message, disabled: lock.isBlocked) { pin in
                    guard lock.verify(pin) else {
                        message = String(localized: "Неверный PIN")
                        return false
                    }
                    onUnlock()
                    return true
                }
                Button("Забыли PIN?") { forgot() }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GColor.textSecondary)
                    .buttonStyle(.pressable)
                    .padding(.bottom, GSpace.xl)
            }
            .task(id: lock.blockedUntil) {
                while lock.isBlocked, !Task.isCancelled {
                    now = Date()
                    try? await Task.sleep(for: .seconds(1))
                }
                now = Date()
            }
        }
    }

    private var blockedMessage: String? {
        guard let until = lock.blockedUntil, until > now else { return nil }
        return String(localized: "Повторите через \(Int(until.timeIntervalSince(now).rounded(.up))) с")
    }

    /// Есть другое связанное устройство — сменить PIN можно там: пароль
    /// этого ребёнок может и знать.
    private func forgot() {
        guard model.sync.otherDevices.isEmpty else {
            message = String(localized: "Смените PIN на другом вашем устройстве")
            return
        }
        Task {
            guard await ParentalLock.confirmOwner(reason: String(localized: "Сброс PIN")) else { return }
            withAnimation(GMotion.grow) { resetting = true }
        }
    }
}

/// Новый PIN: ввести и повторить.
struct PINSetup: View {
    let done: () -> Void

    @Environment(AppModel.self) private var model
    @State private var first: String?
    @State private var message: String?

    var body: some View {
        PINPad(title: first == nil ? "Придумайте PIN" : "Повторите PIN", message: message) { pin in
            guard let expected = first else {
                message = nil
                withAnimation(GMotion.snappy) { first = pin }
                return true
            }
            guard expected == pin else {
                message = String(localized: "PIN не совпал")
                first = nil
                return false
            }
            model.guardian.set(pin)
            done()
            return true
        }
    }
}

/// Показывает карточку, только если она дозволена зрителю.
struct AgeGated<Content: View>: View {
    let item: MediaSummary?
    @ViewBuilder let content: () -> Content

    @Environment(AppModel.self) private var model
    @State private var allowed: Bool?

    var body: some View {
        if !model.isChild {
            content()
        } else if allowed ?? item.flatMap({ model.catalog.age.known($0) }) == true {
            content()
        } else {
            VStack(spacing: GSpace.l) {
                if item == nil || allowed == false {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(GColor.textPrimary)
                        .frame(width: 88, height: 88)
                        .background(GColor.raised, in: .circle)
                    Text("Недоступно в детском профиле")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(GColor.textPrimary)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView()
                }
            }
            .padding(GSpace.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GColor.ground)
            .task {
                guard let item else { return }
                allowed = await model.catalog.allows(item)
            }
        }
    }
}

/// Сменить зрителя попросила ссылка или виджет, а для этого нужен PIN.
struct ProfileSwitchPrompt: ViewModifier {
    let model: AppModel

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { model.pendingSwitch }, set: { model.pendingSwitch = $0 })) { target in
            PINGate {
                model.switchProfile(to: target.id)
                model.pendingSwitch = nil
            }
            .environment(model)
            .closableSheet(width: 420, height: 620)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GColor.surface)
            .presentationBackground(GColor.surface)
            .presentationDragIndicator(.visible)
        }
    }
}
