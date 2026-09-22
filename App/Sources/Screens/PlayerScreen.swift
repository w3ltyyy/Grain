import SwiftUI
import GrainPlayer

/// Полноэкранный плеер.
///
/// Озвучку можно сменить прямо здесь: меню показывает дорожки внутри
/// файла и внешние, подключённые из раздачи.
struct PlayerScreen: View {
    let request: PlaybackRequest

    @Environment(\.dismiss) private var dismiss
    @State private var model = VideoPlayerModel()
    @State private var controlsVisible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
    @State private var resumed = false
    @State private var resumeBanner: TimeInterval?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(model: model)
                .ignoresSafeArea()
                // Поверхность VLC — UIView и забирает касания себе, до
                // жеста показа управления они бы не доходили.
                .allowsHitTesting(false)

            if model.status == .opening || model.status == .buffering {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            if model.status == .failed {
                ContentUnavailableView(
                    "Не удалось открыть видео",
                    systemImage: "exclamationmark.triangle",
                    description: Text("Раздача могла перестать отдавать данные. Попробуйте другое качество.")
                )
                .foregroundStyle(.white)
            }

            if controlsVisible {
                controls
                    .transition(.opacity)
            }

            if let resumeBanner {
                resumeNotice(resumeBanner)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .contentShape(.rect)
        .onTapGesture { toggleControls() }
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            model.load(
                request.url,
                externalAudio: request.externalAudio,
                subtitles: request.subtitles,
                voice: request.voice
            )
            scheduleHide()
        }
        .onDisappear {
            saveProgress()
            model.stop()
        }
        .onChange(of: model.status) {
            scheduleHide()
            resumeIfNeeded()
        }
        .onChange(of: model.duration) { resumeIfNeeded() }
        // Позиция сохраняется раз в десять секунд: если приложение
        // выгрузят посреди фильма, потеряется не больше.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                saveProgress()
            }
        }
    }

    // MARK: - Управление

    private var controls: some View {
        ZStack {
            LinearGradient(
                colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.75)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack {
                topBar
                Spacer()
                centerButtons
                Spacer()
                scrubber
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: .circle)
            }
            Text(request.title)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            tracksMenu
        }
    }

    private var tracksMenu: some View {
        Menu {
            let audio = model.audioTracks.filter { $0.id >= 0 }
            if !audio.isEmpty {
                Section("Озвучка") {
                    ForEach(audio) { track in
                        Button {
                            model.selectAudio(track)
                        } label: {
                            if track.id == model.currentAudio {
                                Label(track.name, systemImage: "checkmark")
                            } else {
                                Text(track.name)
                            }
                        }
                    }
                }
            }
            Section("Субтитры") {
                Button {
                    model.selectSubtitle(nil)
                } label: {
                    if model.currentSubtitle == nil {
                        Label("Выключены", systemImage: "checkmark")
                    } else {
                        Text("Выключены")
                    }
                }
                ForEach(model.subtitleTracks) { track in
                    Button {
                        model.selectSubtitle(track)
                    } label: {
                        if track.id == model.currentSubtitle {
                            Label(track.name, systemImage: "checkmark")
                        } else {
                            Text(track.name)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "waveform.badge.mic")
                .font(.headline)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: .circle)
        }
        // Обычный onTapGesture перехватил бы тап, и меню бы не открылось.
        // Одновременный жест только откладывает скрытие управления.
        .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })
    }

    private var centerButtons: some View {
        HStack(spacing: 56) {
            Button { model.skip(by: -10); scheduleHide() } label: {
                Image(systemName: "gobackward.10").font(.system(size: 30))
            }
            Button { model.togglePlay(); scheduleHide() } label: {
                Image(systemName: model.status == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 44))
                    .frame(width: 64, height: 64)
            }
            Button { model.skip(by: 10); scheduleHide() } label: {
                Image(systemName: "goforward.10").font(.system(size: 30))
            }
        }
    }

    private var scrubber: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubbing ?? model.time },
                    set: { scrubbing = $0 }
                ),
                in: 0...max(1, model.duration)
            ) { editing in
                if !editing, let target = scrubbing {
                    model.seek(to: target)
                    scrubbing = nil
                    scheduleHide()
                } else {
                    hideTask?.cancel()
                }
            }
            .tint(Palette.lamp)

            HStack {
                Text(Self.format(scrubbing ?? model.time))
                Spacer()
                Text("−" + Self.format(max(0, model.duration - (scrubbing ?? model.time))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    // MARK: - Продолжение

    /// Прыгает на сохранённую позицию, как только известна длительность —
    /// раньше перемотка по доле файла невозможна.
    private func resumeIfNeeded() {
        guard !resumed, let position = request.resumeAt,
              model.status == .playing, model.duration > 0 else { return }
        resumed = true
        model.seek(to: position)
        withAnimation(.snappy) { resumeBanner = position }
        Task {
            try? await Task.sleep(for: .seconds(6))
            withAnimation(.snappy) { resumeBanner = nil }
        }
    }

    private func resumeNotice(_ position: TimeInterval) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Text("Продолжаем с \(Self.format(position))")
                    .font(.subheadline.weight(.semibold))
                Button("С начала") {
                    model.seek(to: 0)
                    withAnimation(.snappy) { resumeBanner = nil }
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Palette.lamp)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: .capsule)
            .padding(.bottom, controlsVisible ? 110 : 40)
        }
        .foregroundStyle(.white)
    }

    /// Пока перемотка к сохранённому месту не случилась, плеер стоит в
    /// начале файла. Сохранение в этот момент затёрло бы настоящую позицию
    /// первыми секундами — фильм, закрытый во время буферизации, пропадал
    /// из «Продолжить просмотр».
    private func saveProgress() {
        guard model.duration > 0, model.time > 0 else { return }
        guard request.resumeAt == nil || resumed else { return }
        request.onProgress?(model.time, model.duration)
    }

    // MARK: - Видимость

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
        scheduleHide()
    }

    /// Прячет управление через несколько секунд, пока видео идёт.
    private func scheduleHide() {
        hideTask?.cancel()
        guard model.status == .playing else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, scrubbing == nil else { return }
            withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
        }
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Что и как воспроизводить.
struct PlaybackRequest: Identifiable {
    let url: URL
    let title: String
    var externalAudio: [LabeledTrack] = []
    var subtitles: [LabeledTrack] = []
    /// Перевод, выбранный в листе «Как смотреть», — по нему включится
    /// совпадающая дорожка.
    var voice: String?
    /// С какого места продолжить.
    var resumeAt: TimeInterval?
    /// Сохранение позиции для «Продолжить просмотр».
    var onProgress: (@MainActor (TimeInterval, TimeInterval) -> Void)?

    var id: URL { url }
}
