import SwiftUI

/// Связать устройства: показать QR и код — или ввести код, отсканировать QR.
///
/// Экран-событие (см. Design/DESIGN.md): здесь допустим один выразительный
/// приём. Это QR, который собирается из точек от центра, и мягкий свет за
/// ним. Всё остальное — тихо: крупный заголовок, одна строка пояснения,
/// код как посадочный талон.
struct PairingScreen: View {
    enum Mode: Hashable { case show, enter, scan }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var mode: Mode
    @State private var code = ""
    @State private var codeIssuedAt = Date()
    @State private var publishError: String?
    @State private var entry = ""
    @State private var joining = false
    @State private var joinError: String?
    @State private var shake = 0
    @State private var linkedName: String?
    @State private var baseline: Set<String> = []

    private var sync: LibrarySync { model.sync }
    private static let codeLifetime: TimeInterval = 10 * 60

    private var modes: [Mode] {
        #if os(iOS)
        [.show, .scan, .enter]
        #else
        [.show, .enter]
        #endif
    }

    var body: some View {
        // Фон — подложкой: его световые пятна шире экрана и не должны
        // растягивать раскладку.
        VStack(spacing: 0) {
            if let linkedName {
                PairingSuccess(name: linkedName) { dismiss() }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                header
                GSegmented(modes, selection: $mode.animation(GMotion.spring)) { title($0) }
                    .frame(maxWidth: 340)
                    .padding(.top, GSpace.xl)
                content
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, GSpace.xl)
        .padding(.top, GSpace.xxxl)
        .padding(.bottom, GSpace.xl)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PairingBackdrop() }
        .environment(\.colorScheme, .dark)
        .animation(GMotion.spring, value: linkedName)
        .animation(GMotion.spring, value: mode)
        .sensoryFeedback(.success, trigger: linkedName)
        .sensoryFeedback(.error, trigger: shake)
        .task { baseline = Set(sync.otherDevices) }
        .task(id: mode) { if mode == .show { await runShowing() } }
    }

    private func title(_ mode: Mode) -> String {
        switch mode {
        case .show: "Мой код"
        case .enter: "Ввести код"
        case .scan: "Сканировать"
        }
    }

    private var header: some View {
        VStack(spacing: GSpace.s) {
            Text("Синхронизация").gEyebrowStyle()
            Text("Связать устройства")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.8)
                .foregroundStyle(GColor.textPrimary)
            Text(subtitle)
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(minHeight: 38, alignment: .top)
                .contentTransition(.opacity)
        }
    }

    private var subtitle: String {
        switch mode {
        case .show: "Наведите камеру iPhone на код или введите его на другом устройстве"
        case .enter: "Код показан на другом устройстве в разделе «Синхронизация»"
        case .scan: "Наведите камеру на QR-код на экране другого устройства"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .show: showing
        case .enter: entering
        case .scan:
            #if os(iOS)
            scanning
            #else
            EmptyView()
            #endif
        }
    }

    // MARK: - Показать код

    private var showing: some View {
        VStack(spacing: GSpace.xl) {
            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(.white)
                    .shadow(color: .white.opacity(0.10), radius: 40)
                if let space = sync.space {
                    QRCodeView(text: space.pairingLink(deviceName: LibrarySync.deviceName).absoluteString)
                        .padding(22)
                } else {
                    GSpinner(size: 22).foregroundStyle(.black.opacity(0.4))
                }
            }
            .frame(width: GPlatform.isMac ? 286 : 268, height: GPlatform.isMac ? 286 : 268)
            .modifier(Breathing())

            VStack(spacing: GSpace.m) {
                CodePlate(code: code)
                    .opacity(code.isEmpty ? 0.3 : 1)
                if let publishError {
                    Text(publishError)
                        .font(.gCaption)
                        .foregroundStyle(GColor.warning)
                        .multilineTextAlignment(.center)
                } else {
                    ExpiryLine(issuedAt: codeIssuedAt, lifetime: Self.codeLifetime)
                }
            }

            WaitingLabel()
        }
        .padding(.top, GSpace.xxl)
    }

    /// Пока виден «Мой код»: публикуем пропуск, обновляем его до истечения
    /// и раз в две секунды смотрим, не появилось ли новое устройство.
    private func runShowing() async {
        _ = sync.ensureSpace()
        while !Task.isCancelled {
            await issueCode()
            let deadline = codeIssuedAt.addingTimeInterval(Self.codeLifetime - 5)
            while !Task.isCancelled, Date() < deadline {
                try? await Task.sleep(for: .seconds(2))
                await sync.syncNow()
                if let fresh = sync.otherDevices.first(where: { !baseline.contains($0) }) {
                    linkedName = fresh
                    return
                }
            }
        }
    }

    private func issueCode() async {
        let fresh = PairingCode.generate()
        do {
            try await sync.publishCode(fresh)
            withAnimation(GMotion.fade) {
                code = fresh
                codeIssuedAt = Date()
                publishError = nil
            }
        } catch {
            publishError = "Код не получилось выдать: \(error.localizedDescription). QR работает и так."
            codeIssuedAt = Date()
        }
    }

    // MARK: - Ввести код

    private var entering: some View {
        VStack(spacing: GSpace.xl) {
            CodeEntry(text: $entry, disabled: joining)
                .modifier(Shake(trigger: shake))
                .animation(.linear(duration: 0.45), value: shake)
                .onChange(of: entry) { _, value in
                    joinError = nil
                    if value.count == PairingCode.length { Task { await join(code: value) } }
                }
            Group {
                if joining {
                    HStack(spacing: GSpace.s) {
                        GSpinner(size: 14)
                        Text("Связываем…")
                    }
                    .foregroundStyle(GColor.textSecondary)
                } else if let joinError {
                    Text(joinError).foregroundStyle(GColor.warning)
                } else {
                    Text("Восемь символов, регистр не важен").foregroundStyle(GColor.textTertiary)
                }
            }
            .font(.gCallout)
            .multilineTextAlignment(.center)
            .frame(minHeight: 40, alignment: .top)
        }
        .padding(.top, GSpace.xxxl)
    }

    private func join(code: String) async {
        joining = true
        defer { joining = false }
        do {
            let name = try await sync.redeem(code: code)
            linkedName = name ?? "другим устройством"
        } catch {
            joinError = error.localizedDescription
            shake += 1
            entry = ""
        }
    }

    // MARK: - Сканировать (iPhone)

    #if os(iOS)
    @State private var cameraDenied = false

    private var scanning: some View {
        VStack(spacing: GSpace.l) {
            ZStack {
                if cameraDenied {
                    VStack(spacing: GSpace.m) {
                        Image(systemName: "camera").font(.system(size: 26, weight: .light))
                        Text("Нет доступа к камере. Разрешите его в Настройках или введите код.")
                            .font(.gCallout)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(GColor.textSecondary)
                    .padding(GSpace.xl)
                } else {
                    QRScanner(onCode: scanned) { cameraDenied = true }
                }
                ScanBrackets()
            }
            .frame(width: 280, height: 280)
            .background(GColor.surface)
            .clipShape(.rect(cornerRadius: 34, style: .continuous))
            Text("Или откройте обычную Камеру — ссылка из кода сама откроет Grain")
                .font(.gCaption)
                .foregroundStyle(GColor.textTertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, GSpace.xl)
    }

    private func scanned(_ text: String) {
        guard let url = URL(string: text), let (space, name) = SyncSpace.fromPairingLink(url) else { return }
        sync.link(space)
        linkedName = name ?? "другим устройством"
    }
    #endif
}

// MARK: - Части

/// Фон: чёрный зал, два мягких световых пятна медленно дрейфуют за кодом,
/// поверх — неподвижное зерно плёнки.
private struct PairingBackdrop: View {
    @State private var drift = false

    var body: some View {
        ZStack {
            GColor.ground
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.11), .clear], center: .center, startRadius: 0, endRadius: 260))
                .frame(width: 520, height: 520)
                .offset(x: drift ? -70 : 60, y: drift ? -150 : -60)
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.75).opacity(0.07), .clear], center: .center, startRadius: 0, endRadius: 300))
                .frame(width: 600, height: 600)
                .offset(x: drift ? 90 : -40, y: drift ? 220 : 120)
            FilmGrain(animated: false).opacity(0.35)
        }
        .ignoresSafeArea()
        .looping($drift, .easeInOut(duration: 16).repeatForever(autoreverses: true))
        .allowsHitTesting(false)
    }
}

/// Карточка кода чуть «дышит» светом, пока ждёт второе устройство.
private struct Breathing: ViewModifier {
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .strokeBorder(.white.opacity(on ? 0.35 : 0.08), lineWidth: 1)
                    .padding(-7)
            }
            .looping($on, .easeInOut(duration: 2.4).repeatForever(autoreverses: true))
    }
}

/// Код как посадочный талон: две группы по четыре знака в отдельных клетках.
private struct CodePlate: View {
    let code: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: GSpace.m) {
            HStack(spacing: 6) {
                ForEach(Array(padded.enumerated()), id: \.offset) { index, character in
                    if index == 4 {
                        Circle().fill(GColor.textTertiary).frame(width: 4, height: 4).padding(.horizontal, 4)
                    }
                    Text(String(character))
                        .font(.system(size: 24, weight: .semibold, design: .monospaced))
                        .foregroundStyle(GColor.textPrimary)
                        .frame(width: 30, height: 42)
                        .background(GColor.raised, in: .rect(cornerRadius: GRadius.s, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: GRadius.s, style: .continuous).strokeBorder(GColor.hairline)
                        }
                        .contentTransition(.numericText())
                }
            }
            Button {
                copy(code)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(copied ? GColor.positive : GColor.textSecondary)
                    .frame(width: 36, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.pressable(scale: 0.9))
            .disabled(code.isEmpty)
            .help("Скопировать код")
            .accessibilityLabel("Скопировать код")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Код \(PairingCode.display(code))")
    }

    private var padded: [Character] {
        Array(code.isEmpty ? String(repeating: "·", count: PairingCode.length) : code)
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// Тонкая линия срока действия кода и оставшиеся минуты.
private struct ExpiryLine: View {
    let issuedAt: Date
    let lifetime: TimeInterval

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, lifetime - context.date.timeIntervalSince(issuedAt))
            VStack(spacing: 6) {
                GeometryReader { proxy in
                    Capsule().fill(GColor.hairline)
                        .overlay(alignment: .leading) {
                            Capsule().fill(GColor.textTertiary)
                                .frame(width: proxy.size.width * left / lifetime)
                                .animation(.linear(duration: 1), value: left)
                        }
                }
                .frame(width: 180, height: 2)
                Text("Код действует \(Int(left) / 60):\(String(format: "%02d", Int(left) % 60))")
                    .font(.gCaption.monospacedDigit())
                    .foregroundStyle(GColor.textTertiary)
            }
        }
    }
}

/// «Ждём второе устройство» с мягко пульсирующей точкой.
private struct WaitingLabel: View {
    @State private var pulse = false

    var body: some View {
        HStack(spacing: GSpace.s) {
            Circle()
                .fill(GColor.textSecondary)
                .frame(width: 6, height: 6)
                .opacity(pulse ? 1 : 0.25)
                .looping($pulse, .easeInOut(duration: 0.9).repeatForever(autoreverses: true))
            Text("Ждём второе устройство")
                .font(.gCallout)
                .foregroundStyle(GColor.textSecondary)
        }
    }
}

/// Восемь клеток для кода. Настоящее поле ввода спрятано под ними — так
/// работают и клавиатура, и вставка из буфера.
private struct CodeEntry: View {
    @Binding var text: String
    let disabled: Bool
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            TextField("", text: Binding(
                get: { text },
                set: { text = PairingCode.normalize($0) }
            ))
            .focused($focused)
            .disabled(disabled)
            #if os(iOS)
            .textInputAutocapitalization(.characters)
            .keyboardType(.asciiCapable)
            #endif
            .autocorrectionDisabled()
            .opacity(0.02)
            .frame(width: 1, height: 1)

            HStack(spacing: 6) {
                ForEach(0..<PairingCode.length, id: \.self) { index in
                    if index == 4 {
                        Circle().fill(GColor.textTertiary).frame(width: 4, height: 4).padding(.horizontal, 4)
                    }
                    cell(index)
                }
            }
            .contentShape(.rect)
            .onTapGesture { focused = true }
        }
        .onAppear { focused = true }
    }

    private func cell(_ index: Int) -> some View {
        let characters = Array(text)
        let filled = index < characters.count
        let active = focused && index == characters.count
        return ZStack {
            RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                .fill(GColor.raised)
            RoundedRectangle(cornerRadius: GRadius.m, style: .continuous)
                .strokeBorder(active ? GColor.textSecondary : GColor.hairline, lineWidth: active ? 1.5 : 1)
            if filled {
                Text(String(characters[index]))
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .foregroundStyle(GColor.textPrimary)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else if active {
                Caret()
            }
        }
        .frame(width: 36, height: 50)
        .animation(GMotion.spring, value: text)
    }
}

private struct Caret: View {
    @State private var on = false

    var body: some View {
        Capsule()
            .fill(GColor.textPrimary)
            .frame(width: 2, height: 22)
            .opacity(on ? 1 : 0)
            .looping($on, .easeInOut(duration: 0.55).repeatForever(autoreverses: true))
    }
}

/// Ошибка — короткое покачивание из стороны в сторону.
private struct Shake: ViewModifier, Animatable {
    var trigger: Int
    var animatableData: CGFloat

    init(trigger: Int) {
        self.trigger = trigger
        animatableData = CGFloat(trigger)
    }

    func body(content: Content) -> some View {
        content.offset(x: sin(animatableData * .pi * 6) * 8 * (1 - (animatableData - floor(animatableData))))
    }
}

#if os(iOS)
/// Уголки рамки сканера.
private struct ScanBrackets: View {
    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = 26, length: CGFloat = 34
            Path { path in
                let w = proxy.size.width, h = proxy.size.height
                for (x, y, dx, dy) in [(inset, inset, 1.0, 1.0), (w - inset, inset, -1.0, 1.0),
                                       (inset, h - inset, 1.0, -1.0), (w - inset, h - inset, -1.0, -1.0)] {
                    path.move(to: CGPoint(x: x, y: y + dy * length))
                    path.addLine(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x + dx * length, y: y))
                }
            }
            .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }
}
#endif

/// Готово: галочка прорисовывается, ниже — с кем связались.
private struct PairingSuccess: View {
    let name: String
    let done: () -> Void
    @State private var drawn: CGFloat = 0

    var body: some View {
        VStack(spacing: GSpace.l) {
            Spacer()
            ZStack {
                Circle()
                    .strokeBorder(GColor.hairlineStrong, lineWidth: 1)
                    .frame(width: 112, height: 112)
                Circle()
                    .trim(from: 0, to: drawn)
                    .stroke(GColor.textPrimary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 112, height: 112)
                CheckShape()
                    .trim(from: 0, to: max(0, drawn * 1.6 - 0.6))
                    .stroke(GColor.textPrimary, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 40, height: 30)
            }
            VStack(spacing: GSpace.s) {
                Text("Готово")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(GColor.textPrimary)
                Text("Связано с «\(name)». История, «Буду смотреть» и озвучки теперь общие.")
                    .font(.gCallout)
                    .foregroundStyle(GColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            GButton("Готово", variant: .primary, fullWidth: true, action: done)
                .frame(maxWidth: 300)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9)) { drawn = 1 }
        }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.width * 0.38, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

/// Приглашение из ссылки `grain://pair?…`: связать только после явного
/// согласия — иначе чужая ссылка увела бы историю в чужое пространство.
struct PendingPairing: Identifiable {
    let id = UUID()
    let space: SyncSpace
    let deviceName: String?
}

struct PairingLinkPrompt: ViewModifier {
    /// Модель передаётся явно: модификатор висит в корне окна, снаружи
    /// `.environment(model)`.
    let model: AppModel

    func body(content: Content) -> some View {
        content.alert(
            "Связать это устройство?",
            isPresented: Binding(get: { model.pendingPairing != nil }, set: { if !$0 { model.pendingPairing = nil } }),
            presenting: model.pendingPairing
        ) { pending in
            Button("Связать") {
                model.sync.link(pending.space)
                model.pendingPairing = nil
            }
            Button("Отмена", role: .cancel) { model.pendingPairing = nil }
        } message: { pending in
            Text("История, «Буду смотреть» и озвучки станут общими с «\(pending.deviceName ?? "другим устройством")». Связывайте только свои устройства.")
        }
    }
}

extension PairingScreen.Mode: Identifiable {
    var id: Self { self }
}
