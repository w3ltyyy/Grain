import SwiftUI
import GrainPlayer

/// Субтитры и звук: размер и подложка субтитров, сдвиги по времени.
struct PlaybackSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @State private var style = SubtitleStyle()
    @State private var reloadTask: Task<Void, Never>?

    private var video: VideoPlayerModel { model.player.video }

    var body: some View {
        PlayerSheetFrame(title: "Субтитры и звук") {
            VStack(spacing: GSpace.l) {
                // Живой образец — видно, каким станет текст.
                Text("Образец субтитров")
                    .font(.system(size: 17 * CGFloat(style.scale) / 100, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(style.background ? Color.black.opacity(0.6) : .clear, in: .rect(cornerRadius: 8))
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .background(Color(white: 0.22), in: .rect(cornerRadius: GRadius.xl, style: .continuous))
                    .animation(Motion.snappy, value: style)
                VStack(spacing: GSpace.s) {
                    HStack {
                        Text("Размер")
                        Spacer()
                        Text("\(style.scale) %")
                            .monospacedDigit()
                            .foregroundStyle(GColor.textSecondary)
                            .contentTransition(.numericText())
                    }
                    .font(.system(size: 16, weight: .medium))
                    GSlider(
                        value: Binding(get: { Double(style.scale) }, set: { style.scale = Int($0.rounded()) }),
                        in: 60...200, step: 10
                    ) { editing in
                        if !editing { apply() }
                    }
                    .frame(height: 28)
                }
                Toggle("Подложка", isOn: $style.background)
                    .toggleStyle(.grain)
                    .font(.system(size: 16, weight: .medium))
                    .onChange(of: style.background) { apply() }
            }
            .modifier(SheetTile())

            VStack(spacing: GSpace.l) {
                delayRow(title: "Сдвиг субтитров", value: Binding(
                    get: { video.subtitleDelay },
                    set: { video.subtitleDelay = $0 }
                ))
                delayRow(title: "Сдвиг звука", value: Binding(
                    get: { video.audioDelay },
                    set: { video.audioDelay = $0 }
                ))
            }
            .modifier(SheetTile())
        }
        .onAppear { style = model.subtitleStyle }
    }

    /// Шаг — десятая секунды; нажатие на число сбрасывает.
    private func delayRow(title: LocalizedStringKey, value: Binding<TimeInterval>) -> some View {
        HStack(spacing: GSpace.s) {
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(GColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: GSpace.s)
            stepButton("minus") { value.wrappedValue -= 0.1 }
            Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))) с")
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(GColor.textPrimary)
                .frame(minWidth: 62)
                .contentTransition(.numericText())
                .onTapGesture { value.wrappedValue = 0 }
            stepButton("plus") { value.wrappedValue += 0.1 }
        }
        .sensoryFeedback(.selection, trigger: value.wrappedValue)
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(GColor.textPrimary)
                .frame(width: 40, height: 40)
                .background(GColor.textPrimary.opacity(0.12), in: .circle)
        }
        .buttonStyle(.pressable(scale: 0.88))
        .buttonRepeatBehavior(.enabled)
    }

    /// Стиль субтитров VLC читает при открытии видео, поэтому применяется
    /// перезапуском с той же секунды. Чтобы ползунок не дёргал видео на
    /// каждом шаге — с небольшой задержкой.
    private func apply() {
        guard style != model.subtitleStyle else { return }
        model.subtitleStyle = style
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            video.reload(style: style)
        }
    }
}

/// Трансляция на телевизор: Chromecast, Google TV и Android TV в сети.
struct CastSheet: View {
    @Environment(AppModel.self) private var model
    private var dismiss = DismissSurface()
    @Environment(\.openURL) private var openURL
    @State private var searchedLong = false

    private var video: VideoPlayerModel { model.player.video }

    /// Настройки доступа к локальной сети.
    static var networkSettingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)
        #else
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork")
        #endif
    }

    var body: some View {
        PlayerSheetFrame(title: "На телевизор") {
            if video.castingTo != nil || model.player.airPlayer != nil {
                GButton(String(localized: "Вернуть на устройство"), symbol: "arrow.uturn.backward", variant: .primary, size: .large, fullWidth: true) {
                    if video.castingTo != nil { video.cast(to: nil) } else { model.player.stopAirPlay() }
                    dismiss()
                }
            }
            if model.player.airPlayer == nil { airPlay }
            if video.castPermissionDenied {
                VStack(alignment: .leading, spacing: GSpace.m) {
                    Text("Нет доступа к локальной сети")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Text("Разрешите доступ в настройках, чтобы найти телевизор.")
                        .font(.system(size: 15))
                        .foregroundStyle(GColor.textSecondary)
                    GButton(String(localized: "Открыть настройки"), variant: .secondary) {
                        if let url = Self.networkSettingsURL { openURL(url) }
                    }
                }
                .modifier(SheetTile())
            } else {
                targets
            }
        }
        .animation(Motion.spring, value: video.castTargets)
        .animation(Motion.spring, value: searchedLong)
        .onAppear { video.startCastDiscovery() }
        .task {
            try? await Task.sleep(for: .seconds(8))
            searchedLong = true
        }
    }

    /// AirPlay — Apple TV и телевизоры с AirPlay 2. Принимает только MP4.
    private var airPlay: some View {
        let available = model.player.canAirPlay
        return Button {
            model.player.startAirPlay()
            dismiss()
        } label: {
            row(symbol: "airplayvideo", title: "AirPlay",
                detail: available ? nil : String(localized: "Недоступно для этого файла"), selected: false)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .disabled(!available)
        .opacity(available ? 1 : 0.5)
        .modifier(SheetTile(padding: GSpace.s))
    }

    private var targets: some View {
        VStack(spacing: 2) {
            if video.castTargets.isEmpty {
                HStack(spacing: GSpace.m) {
                    if searchedLong {
                        Image(systemName: "tv.slash").font(.system(size: 17, weight: .semibold))
                    } else {
                        GSpinner(size: 18)
                    }
                    Text(searchedLong ? "Телевизоры не найдены" : "Поиск телевизоров")
                        .font(.system(size: 16, weight: .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(GColor.textSecondary)
                .padding(GSpace.m)
            }
            ForEach(video.castTargets) { target in
                Button {
                    video.cast(to: target)
                    dismiss()
                } label: {
                    row(symbol: target.isChromecast ? "tv.and.mediabox.fill" : "tv.fill", title: target.name,
                        detail: nil, selected: video.castingTo?.name == target.name)
                }
                .buttonStyle(.pressable(scale: 0.98))
            }
        }
        .modifier(SheetTile(padding: GSpace.s))
    }

    private func row(symbol: String, title: String, detail: String?, selected: Bool) -> some View {
        HStack(spacing: GSpace.m) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
                .frame(width: 40, height: 40)
                .background(GColor.textPrimary.opacity(0.12), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.system(size: 14))
                        .foregroundStyle(GColor.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .padding(.trailing, GSpace.s)
            }
        }
        .padding(GSpace.s)
        .contentShape(.rect)
    }
}

/// Лист плеера: крупный заголовок и плитки, без системных списков.
private struct PlayerSheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.m) {
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(GColor.textPrimary)
                    .padding(.bottom, GSpace.xs)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, GSpace.l + 4)
            .padding(.top, GSpace.xl + 4)
            .padding(.bottom, GSpace.xl)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background(GColor.surface)
        .presentationBackground(GColor.surface)
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .dark)
    }
}

private struct SheetTile: ViewModifier {
    var padding: CGFloat = GSpace.l

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
    }
}
