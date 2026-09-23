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
            .navigationBarTitleDisplayMode(.inline)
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

/// Трансляция на телевизор: Chromecast и другие приёмники в сети.
struct CastSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var video: VideoPlayerModel { model.player.video }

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
                                if video.castingTo == target {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Palette.accent)
                                }
                            }
                        }
                        .foregroundStyle(.white)
                    }
                } footer: {
                    Text("Телефон и телевизор должны быть в одной сети Wi-Fi. Работает с Chromecast и приставками с поддержкой трансляции.")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("На телевизор")
            .navigationBarTitleDisplayMode(.inline)
            .animation(Motion.spring, value: video.castTargets)
        }
        .onAppear { video.startCastDiscovery() }
    }
}
