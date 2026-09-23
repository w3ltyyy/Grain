import SwiftUI
import GrainPlayer

/// Полноэкранный плеер.
///
/// Жесты как в привычных плеерах: тап — показать управление, двойной тап
/// слева или справа — десять секунд назад или вперёд, щипок — заполнить
/// экран без чёрных полос, вертикальный свайп слева — яркость, справа —
/// громкость. Озвучку, субтитры и скорость можно сменить прямо здесь.
/// В конце серии плеер предлагает следующую и запускает её сам.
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
    /// Что сейчас крутит вертикальный свайп и где он начался.
    @State private var adjust: Adjust?
    @State private var adjustStart: Float?
    @State private var adjustHide: Task<Void, Never>?
    /// Яркость до плеера — возвращается при выходе.
    @State private var initialBrightness: Float?
    /// Обратный отсчёт до следующей серии.
    @State private var nextCountdown: Int?
    @State private var nextTask: Task<Void, Never>?
    @State private var nextCancelled = false
    @State private var nextStarted = false

    private struct SkipBurst: Equatable {
        var forward: Bool
        var seconds: Int
        var tick: Int
    }

    private struct Adjust: Equatable {
        enum Kind { case brightness, volume }
        var kind: Kind
        var level: Float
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

                VolumeHost()
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)

                gestureLayer(size: proxy.size)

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

                if let adjust {
                    adjustIndicator(adjust)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if controlsVisible {
                    controls
                        .transition(.opacity)
                }

                if isNextVisible, let next = request.next {
                    nextCard(next)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }

                if let resumeBanner {
                    resumeNotice(resumeBanner)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: model.status)
            .animation(Motion.spring, value: isNextVisible)
        }
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: skipBurst?.tick)
        .sensoryFeedback(.selection, trigger: filled)
        .onAppear {
            initialBrightness = Brightness.level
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
            nextTask?.cancel()
            if let initialBrightness { Brightness.set(initialBrightness) }
        }
        .onChange(of: model.status) {
            scheduleHide()
            resumeIfNeeded()
            if model.status == .ended, request.next != nil, !nextCancelled { playNext() }
        }
        .onChange(of: isNextVisible) { _, visible in
            visible ? startCountdown() : stopCountdown()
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
    private func gestureLayer(size: CGSize) -> some View {
        let width = size.width
        return Color.clear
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
            .gesture(adjustGesture(in: size))
            .simultaneousGesture(
                MagnifyGesture()
                    .onEnded { value in
                        if value.magnification > 1.1 { filled = true }
                        if value.magnification < 0.9 { filled = false }
                    }
            )
    }

    /// Вертикальный свайп: левая половина — яркость, правая — громкость.
    /// Горизонтальные движения и касания у краёв, где живут системные
    /// жесты, не трогаются.
    private func adjustGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { drag in
                if adjustStart == nil {
                    let vertical = abs(drag.translation.height) > abs(drag.translation.width) * 1.3
                    let y = drag.startLocation.y
                    guard vertical, y > 60, y < size.height - 60 else { return }
                    let kind: Adjust.Kind = drag.startLocation.x < size.width / 2 ? .brightness : .volume
                    let level = kind == .brightness ? Brightness.level : SystemVolume.level
                    adjustStart = level
                    adjust = Adjust(kind: kind, level: level)
                }
                guard let start = adjustStart, var current = adjust else { return }
                let delta = Float(-drag.translation.height / (size.height * 0.55))
                current.level = max(0, min(1, start + delta))
                switch current.kind {
                case .brightness: Brightness.set(current.level)
                case .volume: SystemVolume.set(current.level)
                }
                adjustHide?.cancel()
                withAnimation(.easeOut(duration: 0.15)) { adjust = current }
            }
            .onEnded { _ in
                adjustStart = nil
                adjustHide = Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.3)) { adjust = nil }
                }
            }
    }

    private func adjustIndicator(_ adjust: Adjust) -> some View {
        let icon: String
        switch adjust.kind {
        case .brightness:
            icon = adjust.level < 0.3 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            icon = adjust.level == 0 ? "speaker.slash.fill"
                : adjust.level < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill"
        }
        return HStack {
            if adjust.kind == .volume { Spacer() }
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 22)
                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule()
                            .fill(Palette.accentGradient)
                            .frame(height: proxy.size.height * CGFloat(adjust.level))
                            .shadow(color: Palette.accent.opacity(0.6), radius: 6)
                    }
                }
                .frame(width: 6, height: 150)
                Text("\(Int((adjust.level * 100).rounded()))")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            .foregroundStyle(.white)
            .padding(.vertical, 16)
            .frame(width: 52)
            .background(.ultraThinMaterial, in: .capsule)
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 28)
            if adjust.kind == .brightness { Spacer() }
        }
    }

    // MARK: - Следующая серия

    /// Карточка появляется за 25 секунд до конца — примерно там, где
    /// начинаются титры. У коротких видео её нет: это не сериал.
    private var isNextVisible: Bool {
        guard request.next != nil, !nextCancelled, !nextStarted,
              model.duration > 300, model.status != .opening else { return false }
        return model.duration - model.time <= 25
    }

    private func nextCard(_ next: NextUp) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("СЛЕДУЮЩАЯ СЕРИЯ")
                            .font(.caption2.weight(.heavy))
                            .tracking(1)
                            .foregroundStyle(Palette.accentSoft)
                        Text(next.label ?? "Найдём с тем же переводом")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    Button(action: playNext) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: CGFloat(nextCountdown ?? 10) / 10)
                                .stroke(Palette.accentGradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: "play.fill")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .frame(width: 46, height: 46)
                    }
                    .buttonStyle(.pressable(scale: 0.9))
                    Button {
                        nextCancelled = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.12), in: .circle)
                    }
                }
                .foregroundStyle(.white)
                .padding(.leading, 18)
                .padding(.trailing, 12)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Palette.accent.opacity(0.35))
                }
                .environment(\.colorScheme, .dark)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, controlsVisible ? 120 : 36)
        }
    }

    private func startCountdown() {
        nextTask?.cancel()
        nextCountdown = 10
        nextTask = Task {
            while let left = nextCountdown, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 1)) { nextCountdown = left - 1 }
            }
            guard !Task.isCancelled else { return }
            playNext()
        }
    }

    private func stopCountdown() {
        nextTask?.cancel()
        nextTask = nil
        nextCountdown = nil
    }

    /// Серия засчитывается досмотренной, плеер закрывается, подготовка
    /// берётся за следующую.
    private func playNext() {
        guard let next = request.next, !nextStarted else { return }
        nextStarted = true
        stopCountdown()
        saveProgress()
        dismiss()
        next.start()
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
    /// Следующая серия — плеер предложит её в конце.
    var next: NextUp?
    /// Сохранение позиции для «Продолжить просмотр».
    var onProgress: (@MainActor (TimeInterval, TimeInterval) -> Void)?

    var id: URL { url }
}

/// Следующая серия: подпись и как её запустить.
struct NextUp {
    /// «Сезон 1, серия 4». Нет, когда серию ещё предстоит найти.
    let label: String?
    let start: @MainActor () -> Void
}
