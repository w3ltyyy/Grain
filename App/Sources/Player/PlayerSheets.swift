import SwiftUI
import GrainPlayer

/// Субтитры и звук: размер и подложка субтитров, сдвиги по времени.
struct PlaybackSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @State private var style = SubtitleStyle()
    @State private var reloadTask: Task<Void, Never>?

    private var video: VideoPlayerModel { model.player.video }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Размер")
                            Spacer()
                            Text("\(style.scale)%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(style.scale) },
                                set: { style.scale = Int($0.rounded()) }
                            ),
                            in: 60...200, step: 10
                        ) { editing in
                            if !editing { apply() }
                        }
                        .tint(Palette.accent)
                        // Живой образец — видно, каким станет текст.
                        Text("Так будут выглядеть субтитры")
                            .font(.system(size: 15 * CGFloat(style.scale) / 100, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black, radius: 2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(style.background ? Color.black.opacity(0.6) : .clear, in: .rect(cornerRadius: 6))
                            .frame(maxWidth: .infinity)
                            .animation(Motion.snappy, value: style)
                    }
                    Toggle("Подложка под текстом", isOn: $style.background)
                        .tint(Palette.accent)
                        .onChange(of: style.background) { apply() }
                    delayRow(title: "Сдвиг субтитров", value: Binding(
                        get: { video.subtitleDelay },
                        set: { video.subtitleDelay = $0 }
                    ))
                } header: {
                    Text("Субтитры")
                } footer: {
                    Text("Если субтитры спешат — сдвиньте их позже, отстают — раньше.")
                }

                Section {
                    delayRow(title: "Сдвиг звука", value: Binding(
                        get: { video.audioDelay },
                        set: { video.audioDelay = $0 }
                    ))
                } header: {
                    Text("Звук")
                } footer: {
                    Text("Если губы двигаются раньше голоса — сдвиньте звук раньше.")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Субтитры и звук")
            .inlineNavigationTitle()
        }
        .onAppear { style = model.subtitleStyle }
    }

    /// Шаг — десятая секунды; зажатие меняет быстро.
    private func delayRow(title: String, value: Binding<TimeInterval>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button { value.wrappedValue -= 0.1 } label: {
                Image(systemName: "minus")
                    .frame(width: 34, height: 30)
                    .background(.white.opacity(0.1), in: .capsule)
            }
            .buttonStyle(.plain)
            Text(String(format: "%+.1f с", value.wrappedValue))
                .monospacedDigit()
                .frame(minWidth: 64)
                .contentTransition(.numericText())
                .onTapGesture { value.wrappedValue = 0 }
            Button { value.wrappedValue += 0.1 } label: {
                Image(systemName: "plus")
                    .frame(width: 34, height: 30)
                    .background(.white.opacity(0.1), in: .capsule)
            }
            .buttonStyle(.plain)
        }
        .sensoryFeedback(.selection, trigger: value.wrappedValue)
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
    @Environment(\.dismiss) private var dismiss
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

    /// AirPlay — Apple TV и телевизоры Samsung, LG, Sony с AirPlay 2.
    @ViewBuilder
    private var airPlaySection: some View {
        let center = model.player
        Section {
            if center.airPlayer != nil {
                Button {
                    center.stopAirPlay()
                    dismiss()
                } label: {
                    Label("Вернуть на телефон", systemImage: "iphone")
                }
            } else {
                Button {
                    center.startAirPlay()
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("AirPlay", systemImage: "airplayvideo")
                            .foregroundStyle(center.canAirPlay ? .white : .secondary)
                        Text("Apple TV, Samsung, LG, Sony")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!center.canAirPlay)
            }
        } header: {
            Text("AirPlay")
        } footer: {
            if center.canAirPlay || center.airPlayer != nil {
                Text("Откроется системный плеер — нажмите в нём значок AirPlay и выберите телевизор.")
            } else if let ext = center.request?.url.pathExtension.uppercased(), !ext.isEmpty {
                Text("Этот файл — \(ext), а AirPlay принимает только MP4. Выберите раздачу в MP4 или включите «Повтор экрана» в Пункте управления.")
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if video.castingTo != nil {
                    Button(role: .destructive) {
                        video.cast(to: nil)
                        dismiss()
                    } label: {
                        Label("Смотреть на телефоне", systemImage: "iphone")
                    }
                }

                airPlaySection

                if video.castPermissionDenied {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Нет доступа к локальной сети")
                                .font(.headline)
                            Text("Без него телевизор не найти. Включите «Локальная сеть» для Grain в настройках iPhone.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("Открыть настройки") {
                                if let url = Self.networkSettingsURL { openURL(url) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    Section {
                        if video.castTargets.isEmpty {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Ищем телевизоры в сети…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(video.castTargets) { target in
                            Button {
                                video.cast(to: target)
                                dismiss()
                            } label: {
                                HStack {
                                    Label(target.name, systemImage: target.isChromecast ? "tv.and.mediabox" : "tv")
                                    Spacer()
                                    if video.castingTo?.name == target.name {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Palette.accent)
                                    }
                                }
                            }
                            .foregroundStyle(.white)
                        }
                    } header: {
                        Text("Chromecast и Google TV")
                    } footer: {
                        if searchedLong, video.castTargets.isEmpty {
                            Text("Не нашли ни одного. Поддерживаются Chromecast, Google TV и Android TV — телефон и телевизор должны быть в одной сети Wi‑Fi.")
                        } else {
                            Text("Chromecast, Google TV и Android TV в той же сети Wi‑Fi.")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .tint(Palette.accent)
            .navigationTitle("На телевизор")
            .inlineNavigationTitle()
            .animation(Motion.spring, value: video.castTargets)
            .animation(Motion.spring, value: searchedLong)
        }
        .onAppear { video.startCastDiscovery() }
        .task {
            try? await Task.sleep(for: .seconds(8))
            searchedLong = true
        }
    }
}
