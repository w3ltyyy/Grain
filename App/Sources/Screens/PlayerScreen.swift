import SwiftUI
import GrainPlayer

/// Полноэкранный плеер.
///
/// Жесты как в привычных плеерах: тап — показать управление, двойной тап
/// слева или справа — десять секунд назад или вперёд, щипок — заполнить
/// экран без чёрных полос. Озвучку, субтитры и скорость можно сменить
/// прямо здесь.
struct PlayerScreen: View {
    let request: PlaybackRequest

    @Environment(\.dismiss) private var dismiss
    @State private var model = VideoPlayerModel()
    @State private var controlsVisible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
    @State private var resumed = false
    @State private var resumeBanner: TimeInterval?
    /// Растянуть кадр на весь экран, обрезав края.
    @State private var filled = false
    /// Накопленная перемотка двойными тапами: −30, +20…
    @State private var skipBurst: SkipBurst?
    @State private var skipResetTask: Task<Void, Never>?

    private struct SkipBurst: Equatable {
        var forward: Bool
        var seconds: Int
        var tick: Int
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()

                VideoSurface(model: model)
                    .ignoresSafeArea()
                    .scaleEffect(filled ? fillScale(in: proxy.size) : 1)
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: filled)
                    // Поверхность VLC — UIView и забирает касания себе, до
                    // жестов плеера они бы не доходили.
                    .allowsHitTesting(false)

                gestureLayer(width: proxy.size.width)

                if model.status == .opening || model.status == .buffering {
                    LoadingArc()
                        .frame(width: 54, height: 54)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if model.status == .failed {
                    failure
                }

                if let skipBurst {
                    skipIndicator(skipBurst, width: proxy.size.width)
                        .allowsHitTesting(false)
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
            .animation(.easeInOut(duration: 0.2), value: model.status)
        }
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: skipBurst?.tick)
        .sensoryFeedback(.selection, trigger: filled)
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

    // MARK: - Жесты

    /// Одиночный тап ждёт, не будет ли второго, — иначе двойной тап
    /// сначала показывал бы управление. Двойной объявлен первым: так
    /// SwiftUI сам откладывает одиночный.
    private func gestureLayer(width: CGFloat) -> some View {
        Color.clear
            .contentShape(.rect)
            .ignoresSafeArea()
            .onTapGesture(count: 2) { location in
                if location.x < width * 0.4 {
                    skip(forward: false)
                } else if location.x > width * 0.6 {
                    skip(forward: true)
                } else {
                    filled.toggle()
                }
            }
            .onTapGesture { toggleControls() }
            .gesture(
                MagnifyGesture()
                    .onEnded { value in
                        if value.magnification > 1.1 { filled = true }
                        if value.magnification < 0.9 { filled = false }
                    }
            )
    }

    /// Во сколько раз увеличить кадр, чтобы он закрыл экран целиком.
    private func fillScale(in size: CGSize) -> CGFloat {
        guard let video = model.videoAspect, size.height > 0 else { return 1.2 }
        let screen = size.width / size.height
        return max(video / screen, screen / video)
    }

    private func skip(forward: Bool) {
        model.skip(by: forward ? 10 : -10)
        var burst = skipBurst ?? SkipBurst(forward: forward, seconds: 0, tick: 0)
        if burst.forward != forward { burst = SkipBurst(forward: forward, seconds: 0, tick: burst.tick) }
        burst.seconds += 10
        burst.tick += 1
        withAnimation(Motion.snappy) { skipBurst = burst }
        skipResetTask?.cancel()
        skipResetTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { skipBurst = nil }
        }
    }

    private func skipIndicator(_ burst: SkipBurst, width: CGFloat) -> some View {
        HStack {
            if burst.forward { Spacer() }
            ZStack {
                // Полукруглая подсветка у края, как волна от пальца.
                Ellipse()
                    .fill(.white.opacity(0.08))
                    .frame(width: width * 0.55, height: width * 1.1)
                    .offset(x: burst.forward ? width * 0.12 : -width * 0.12)
                VStack(spacing: 6) {
                    Image(systemName: burst.forward ? "forward.fill" : "backward.fill")
                        .font(.title2)
                        .symbolEffect(.bounce, value: burst.tick)
                    Text("\(burst.forward ? "+" : "−")\(burst.seconds) с")
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText(value: Double(burst.seconds)))
                }
                .foregroundStyle(.white)
            }
            .frame(width: width * 0.4)
            if !burst.forward { Spacer() }
        }
        .transition(.opacity)
    }

    // MARK: - Управление

    private var controls: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.75), location: 0),
                    .init(color: .clear, location: 0.3),
                    .init(color: .clear, location: 0.6),
                    .init(color: .black.opacity(0.85), location: 1),
                ],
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
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .frame(width: 42, height: 42)
                    .background(.ultraThinMaterial, in: .circle)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(request.title)
                    .font(.headline)
                    .lineLimit(1)
                if let voice = request.voice, !voice.isEmpty {
                    Text(voice)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            Spacer()
            HStack(spacing: 4) {
                Button { filled.toggle(); scheduleHide() } label: {
                    Image(systemName: filled
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 40, height: 40)
                }
                speedMenu
                tracksMenu
            }
            .font(.headline)
            .padding(.horizontal, 4)
            .background(.ultraThinMaterial, in: .capsule)
        }
    }

    private var speedMenu: some View {
        Menu {
            Section("Скорость") {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0] as [Float], id: \.self) { value in
                    Button {
                        model.setRate(value)
                        scheduleHide()
                    } label: {
                        let title = value == 1 ? "Обычная" : String(format: "%g×", value)
                        if value == model.rate {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }
        } label: {
            Group {
                if model.rate == 1 {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                } else {
                    Text(String(format: "%g×", model.rate))
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .foregroundStyle(Palette.accent)
                }
            }
            .frame(width: 40, height: 40)
        }
        .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })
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
            Image(systemName: "captions.bubble")
                .frame(width: 40, height: 40)
        }
        // Обычный onTapGesture перехватил бы тап, и меню бы не открылось.
        // Одновременный жест только откладывает скрытие управления.
        .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })
    }

    private var centerButtons: some View {
        HStack(spacing: 48) {
            Button { skip(forward: false); scheduleHide() } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 28, weight: .medium))
                    .frame(width: 56, height: 56)
            }
            Button { model.togglePlay(); scheduleHide() } label: {
                Image(systemName: model.status == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 34, weight: .bold))
                    .contentTransition(.symbolEffect(.replace.downUp))
                    .frame(width: 84, height: 84)
                    .background(.ultraThinMaterial, in: .circle)
                    .overlay { Circle().strokeBorder(.white.opacity(0.12)) }
            }
            .buttonStyle(.pressable(scale: 0.9))
            Button { skip(forward: true); scheduleHide() } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 28, weight: .medium))
                    .frame(width: 56, height: 56)
            }
        }
        .opacity(model.status == .opening ? 0 : 1)
    }

    private var scrubber: some View {
        VStack(spacing: 8) {
            Scrubber(
                value: scrubbing ?? model.time,
                duration: model.duration,
                onChange: { scrubbing = $0; hideTask?.cancel() },
                onCommit: {
                    if let target = scrubbing { model.seek(to: target) }
                    scrubbing = nil
                    scheduleHide()
                }
            )
            .frame(height: 28)

            HStack {
                Text(Self.format(scrubbing ?? model.time))
                Spacer()
                Text("−" + Self.format(max(0, model.duration - (scrubbing ?? model.time))))
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
        }
    }

    private var failure: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(Palette.warn)
            Text("Не удалось открыть видео")
                .font(.headline)
            Text("Раздача могла перестать отдавать данные. Попробуйте другое качество.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Button("Закрыть") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.white.opacity(0.14), in: .capsule)
        }
        .foregroundStyle(.white)
        .padding(32)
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
            HStack(spacing: 14) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Palette.accent)
                Text("Продолжаем с \(Self.format(position))")
                    .font(.subheadline.weight(.semibold))
                Button("С начала") {
                    model.seek(to: 0)
                    withAnimation(.snappy) { resumeBanner = nil }
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: .capsule)
            .padding(.bottom, controlsVisible ? 120 : 40)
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

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

// MARK: - Части

/// Полоса перемотки. Тонкая, пока её не трогают; под пальцем толстеет,
/// а над бегунком всплывает время, куда попадёшь.
private struct Scrubber: View {
    let value: Double
    let duration: Double
    let onChange: (Double) -> Void
    let onCommit: () -> Void

    @State private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fraction = duration > 0 ? max(0, min(1, value / duration)) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(height: dragging ? 8 : 4)
                Capsule()
                    .fill(Palette.accent)
                    .frame(width: max(0, width * fraction), height: dragging ? 8 : 4)
                    .shadow(color: Palette.accent.opacity(0.6), radius: dragging ? 8 : 4)
                Circle()
                    .fill(.white)
                    .frame(width: dragging ? 22 : 14, height: dragging ? 22 : 14)
                    .shadow(color: .black.opacity(0.4), radius: 4)
                    .offset(x: width * fraction - (dragging ? 11 : 7))
                if dragging {
                    Text(PlayerScreen.format(value))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .fixedSize()
                        .offset(
                            x: min(max(0, width * fraction - 30), width - 60),
                            y: -34
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom)))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging { withAnimation(Motion.snappy) { dragging = true } }
                        let x = max(0, min(width, drag.location.x))
                        onChange(duration * x / max(1, width))
                    }
                    .onEnded { _ in
                        withAnimation(Motion.snappy) { dragging = false }
                        onCommit()
                    }
            )
        }
        .sensoryFeedback(.selection, trigger: dragging)
    }
}

/// Вращающаяся дуга цвета акцента — ожидание данных.
private struct LoadingArc: View {
    @State private var spin = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(Palette.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .shadow(color: Palette.accent.opacity(0.7), radius: 8)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
            .onAppear { spin = true }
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
