import SwiftUI
import AVKit
import GrainPlayer
import GrainLibrary

/// Полноэкранный плеер.
///
/// Жесты как в привычных плеерах: тап — показать управление, двойной тап
/// слева или справа — десять секунд назад или вперёд, по центру — кадр
/// во весь экран, вертикальный свайп слева — яркость, справа — громкость,
/// свайп вниз от верхнего края — свернуть. Само воспроизведение живёт в
/// ``PlayerCenter``: этот экран только показывает его и управляет им.
struct PlayerScreen: View {
    @Environment(AppModel.self) private var model

    @State private var controlsVisible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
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
    @State private var countdownTask: Task<Void, Never>?
    @State private var nextCancelled = false
    /// Экран заблокирован от случайных касаний.
    @State private var locked = false
    @State private var lockHintVisible = false
    @State private var showsSettings = false
    @State private var showsCast = false
    @State private var mismatchDismissed = false

    private var center: PlayerCenter { model.player }
    private var video: VideoPlayerModel { center.video }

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
        if let request = center.request {
            content(request)
        }
    }

    private func content(_ request: PlaybackRequest) -> some View {
        GeometryReader { proxy in
            let screen = CGSize(
                width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            )
            ZStack {
                Color.black.ignoresSafeArea()

                // Кадры для «картинки в картинке»: окошко вылетает отсюда.
                PictureInPictureLayer(pip: video.pictureInPicture)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                VideoSurface(model: video)
                    .ignoresSafeArea()
                    .scaleEffect(filled ? fillScale(in: screen) : 1)
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: filled)
                    // Поверхность VLC — UIView и забирает касания себе, до
                    // жестов плеера они бы не доходили.
                    .allowsHitTesting(false)

                VolumeHost()
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)

                gestureLayer(size: proxy.size)

                if video.status == .opening || video.status == .buffering, center.switchingTo == nil {
                    VStack(spacing: 14) {
                        LoadingArc()
                            .frame(width: 54, height: 54)
                            .allowsHitTesting(false)
                        // Пауза затянулась — показываем, что происходит с
                        // раздачей, и даём уйти на другую не дожидаясь.
                        if let info = center.stallInfo {
                            Text(info)
                                .font(.footnote.monospacedDigit().weight(.medium))
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.45), in: .capsule)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                            if center.canFindAnotherSource, center.rescue == nil {
                                Button {
                                    center.findAnotherSource()
                                } label: {
                                    Label("Другая раздача", systemImage: "arrow.triangle.swap")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 9)
                                        .background(.white.opacity(0.16), in: .capsule)
                                }
                                .buttonStyle(.pressable(scale: 0.96))
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            }
                        }
                    }
                    .animation(.snappy, value: center.stallInfo)
                    .transition(.opacity)
                }

                if let target = video.castingTo {
                    castingBanner(target)
                }

                if video.status == .failed {
                    failure
                }

                if let adjust {
                    adjustIndicator(adjust)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if controlsVisible, !locked {
                    controls(request)
                        .transition(.opacity)
                }

                if locked {
                    lockOverlay
                }

                if let offer = center.skipOffer, !locked {
                    skipButton(offer.label)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }

                if let next = request.next, !locked {
                    switch nextPhase {
                    case .countdown:
                        nextCard(next)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    case .hint:
                        nextHint(next)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    case .hidden:
                        EmptyView()
                    }
                }

                if let position = center.resumeBanner {
                    resumeNotice(position)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let mismatch = video.voiceMismatch, !mismatchDismissed {
                    VStack {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "waveform.badge.exclamationmark")
                                .foregroundStyle(Palette.warn)
                            Text("«\(mismatch.wanted)» в этой раздаче не нашлась — играет «\(mismatch.playing)». Сменить можно в меню субтитров и озвучки.")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.white)
                            Button { mismatchDismissed = true } label: {
                                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                            }
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: .rect(cornerRadius: 16, style: .continuous))
                        .environment(\.colorScheme, .dark)
                        .padding(.horizontal, 20)
                        .padding(.top, controlsVisible ? 80 : 30)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: mismatch.wanted) {
                        try? await Task.sleep(for: .seconds(10))
                        withAnimation(Motion.spring) { mismatchDismissed = true }
                    }
                }

                if let state = center.rescue {
                    rescueBanner(state)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let message = center.nextError {
                    VStack {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial, in: .rect(cornerRadius: 16, style: .continuous))
                            .environment(\.colorScheme, .dark)
                            .padding(.horizontal, 20)
                            .padding(.top, 70)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }

                if let airPlayer = center.airPlayer {
                    airPlayOverlay(airPlayer, request: request)
                        .transition(.opacity)
                }

                if video.pictureInPicture.isActive || video.pictureInPicture.isStarting {
                    pipOverlay
                        .transition(.opacity)
                }

                if let label = center.switchingTo {
                    switchingCurtain(label)
                        .transition(.opacity)
                }
            }
            // Размер закреплён: подсветка перемотки и прочие слои не могут
            // раздуть раскладку и растянуть кадр — в горизонтальном
            // положении так и было.
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay {
                if let skipBurst {
                    skipIndicator(skipBurst, size: proxy.size)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: video.status)
            .animation(Motion.spring, value: nextPhase)
            .animation(Motion.spring, value: center.rescue)
            .animation(Motion.spring, value: center.skipOffer?.label)
            .animation(Motion.spring, value: locked)
        }
        .statusBarHidden(!controlsVisible || locked)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: skipBurst?.tick)
        .sensoryFeedback(.selection, trigger: filled)
        .sensoryFeedback(.impact(weight: .medium), trigger: locked)
        .onAppear {
            initialBrightness = Brightness.level
            scheduleHide()
        }
        .onDisappear {
            countdownTask?.cancel()
            if let initialBrightness { Brightness.set(initialBrightness) }
        }
        .onChange(of: video.status) { scheduleHide() }
        .onChange(of: request.id) {
            mismatchDismissed = false
            nextCancelled = false
            stopCountdown()
        }
        .onChange(of: nextPhase == .countdown) { _, counting in
            counting ? startCountdown() : stopCountdown()
        }
        .sheet(isPresented: $showsSettings) {
            PlaybackSettingsSheet()
                .presentationDetents([.medium, .large])
                .presentationBackground(.ultraThinMaterial)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showsCast) {
            CastSheet()
                .presentationDetents([.medium])
                .presentationBackground(.ultraThinMaterial)
                .preferredColorScheme(.dark)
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
                guard !locked else { return }
                if location.x < width * 0.4 {
                    skip(forward: false)
                } else if location.x > width * 0.6 {
                    skip(forward: true)
                } else {
                    filled.toggle()
                }
            }
            .onTapGesture {
                if locked { flashLockHint() } else { toggleControls() }
            }
            .gesture(adjustGesture(in: size))
            .simultaneousGesture(
                MagnifyGesture()
                    .onEnded { value in
                        guard !locked else { return }
                        if value.magnification > 1.1 { filled = true }
                        if value.magnification < 0.9 { filled = false }
                    }
            )
    }

    /// Во сколько раз увеличить кадр, чтобы он закрыл экран целиком.
    /// Считается по всему экрану, с вырезами: иначе в горизонтальном
    /// положении кадр вытягивается сильнее, чем надо.
    private func fillScale(in size: CGSize) -> CGFloat {
        guard let aspect = video.videoAspect, size.height > 0 else { return 1.2 }
        let screen = size.width / size.height
        return max(aspect / screen, screen / aspect)
    }

    /// Вертикальный свайп: левая половина — яркость, правая — громкость.
    /// Свайп вниз от верхнего края сворачивает плеер. Горизонтальные
    /// движения и касания у нижнего края, где живут системные жесты, не
    /// трогаются.
    private func adjustGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { drag in
                guard !locked else { return }
                if drag.startLocation.y < size.height * 0.18 { return }
                if adjustStart == nil {
                    let vertical = abs(drag.translation.height) > abs(drag.translation.width) * 1.3
                    let y = drag.startLocation.y
                    guard vertical, y < size.height - 60 else { return }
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
            .onEnded { drag in
                if !locked, drag.startLocation.y < size.height * 0.18, drag.translation.height > 70 {
                    center.minimize()
                }
                adjustStart = nil
                adjustHide = Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.3)) { adjust = nil }
                }
            }
    }

    private func skip(forward: Bool) {
        let origin = video.time
        video.skip(by: forward ? 10 : -10)
        center.noteSeek(from: origin, to: max(0, origin + (forward ? 10 : -10)))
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

    private func skipIndicator(_ burst: SkipBurst, size: CGSize) -> some View {
        let side = min(size.width, size.height)
        return HStack {
            if burst.forward { Spacer() }
            ZStack {
                // Полукруглая подсветка у края, как волна от пальца.
                Ellipse()
                    .fill(.white.opacity(0.08))
                    .frame(width: side * 0.7, height: side)
                    .offset(x: burst.forward ? side * 0.15 : -side * 0.15)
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
            .frame(width: size.width * 0.4, height: size.height)
            if !burst.forward { Spacer() }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .transition(.opacity)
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
                .frame(width: 6, height: 130)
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

    // MARK: - Управление

    private func controls(_ request: PlaybackRequest) -> some View {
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
                topBar(request)
                Spacer()
                centerButtons
                Spacer()
                bottomBar
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .foregroundStyle(.white)
    }

    /// Верхняя панель. Если название с серией и переводом не помещается
    /// рядом с кнопками (телефон вертикально), оно уходит строкой ниже —
    /// раньше перевод обрезался до «Официальны…».
    private func topBar(_ request: PlaybackRequest) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                minimizeButton
                titleBlock(request)
                    // Целиком или никак: обрезанный вариант уступает место
                    // раскладке в две строки.
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                actionButtons
                closeButton
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    minimizeButton
                    Spacer(minLength: 8)
                    actionButtons
                    closeButton
                }
                titleBlock(request)
                    .padding(.leading, 4)
            }
        }
    }

    private var minimizeButton: some View {
        Button { center.minimize() } label: {
            Image(systemName: "chevron.down")
                .font(.headline)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: .circle)
        }
    }

    private var closeButton: some View {
        Button { center.close() } label: {
            Image(systemName: "xmark")
                .font(.headline)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: .circle)
        }
    }

    private func titleBlock(_ request: PlaybackRequest) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(request.title)
                .font(.headline)
                .lineLimit(1)
            let details = [request.episodeLabel, request.voice].compactMap { $0 }.filter { !$0.isEmpty }
            if !details.isEmpty {
                Text(details.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 2) {
            if PictureInPicture.isSupported, video.castingTo == nil {
                Button { center.startPictureInPicture() } label: {
                    Image(systemName: "pip.enter")
                        .frame(width: 38, height: 40)
                }
                .disabled(!video.canPictureInPicture)
            }
            Button { showsCast = true } label: {
                Image(systemName: video.castingTo == nil ? "tv" : "tv.inset.filled")
                    .foregroundStyle(video.castingTo == nil ? .white : Palette.accentSoft)
                    .frame(width: 38, height: 40)
            }
            tracksMenu
            moreMenu
        }
        .font(.headline)
        .padding(.horizontal, 4)
        .background(.ultraThinMaterial, in: .capsule)
    }

    /// Скорость, кадр, блокировка, звук и субтитры — всё, что нужно редко.
    private var moreMenu: some View {
        Menu {
            Button {
                filled.toggle()
            } label: {
                Label(filled ? "Вписать кадр" : "Кадр во весь экран",
                      systemImage: filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0] as [Float], id: \.self) { value in
                    Button {
                        video.setRate(value)
                    } label: {
                        let title = value == 1 ? "Обычная" : String(format: "%g×", value)
                        if value == video.rate {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            } label: {
                Label("Скорость · \(video.rate == 1 ? "обычная" : String(format: "%g×", video.rate))",
                      systemImage: "gauge.with.dots.needle.67percent")
            }
            Button { showsSettings = true } label: {
                Label("Субтитры и звук", systemImage: "slider.horizontal.3")
            }
            Button { lock() } label: {
                Label("Заблокировать экран", systemImage: "lock.fill")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 38, height: 40)
        }
        .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })
    }

    private var tracksMenu: some View {
        Menu {
            let audio = video.audioTracks.filter { $0.id >= 0 }
            if !audio.isEmpty {
                Section("Озвучка") {
                    ForEach(audio) { track in
                        Button {
                            video.selectAudio(track)
                        } label: {
                            if track.id == video.currentAudio {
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
                    video.selectSubtitle(nil)
                } label: {
                    if video.currentSubtitle == nil {
                        Label("Выключены", systemImage: "checkmark")
                    } else {
                        Text("Выключены")
                    }
                }
                ForEach(video.subtitleTracks) { track in
                    Button {
                        video.selectSubtitle(track)
                    } label: {
                        if track.id == video.currentSubtitle {
                            Label(track.name, systemImage: "checkmark")
                        } else {
                            Text(track.name)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "captions.bubble")
                .frame(width: 38, height: 40)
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
            Button { video.togglePlay(); scheduleHide() } label: {
                Image(systemName: video.status == .playing ? "pause.fill" : "play.fill")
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
        .opacity(video.status == .opening ? 0 : 1)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Scrubber(
                value: scrubbing ?? video.time,
                duration: video.duration,
                onChange: { scrubbing = $0; hideTask?.cancel() },
                onCommit: {
                    if let target = scrubbing {
                        center.noteSeek(from: video.time, to: target)
                        video.seek(to: target)
                    }
                    scrubbing = nil
                    scheduleHide()
                }
            )
            .frame(height: 28)

            HStack {
                Text(Self.format(scrubbing ?? video.time))
                Spacer()
                Text("−" + Self.format(max(0, video.duration - (scrubbing ?? video.time))))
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
            Text("Раздача могла перестать отдавать данные.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Ещё раз") { center.retry() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.white.opacity(0.14), in: .capsule)
                if center.canFindAnotherSource {
                    Button("Другая раздача") { center.findAnotherSource() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Palette.accentGradient, in: .capsule)
                }
            }
            Button("Закрыть") { center.close() }
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
        }
        .foregroundStyle(.white)
        .padding(32)
    }

    private func castingBanner(_ target: CastTarget) -> some View {
        VStack(spacing: 12) {
            Image(systemName: target.isChromecast ? "tv.and.mediabox" : "tv")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Palette.accentGradient)
            Text("Идёт на «\(target.name)»")
                .font(.headline)
            Text("Управляйте воспроизведением здесь")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    // MARK: - AirPlay

    /// Во время AirPlay — системный плеер со своим значком AirPlay и
    /// кнопка вернуть видео на телефон.
    private func airPlayOverlay(_ player: AVPlayer, request: PlaybackRequest) -> some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            AirPlayPlayerView(player: player)
                .ignoresSafeArea()
            HStack(spacing: 12) {
                Button { center.stopAirPlay() } label: {
                    Label("На телефон", systemImage: "iphone")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: .capsule)
                }
                Spacer()
                AirPlayRoutePicker()
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: .circle)
                Button { center.minimize() } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: .circle)
                }
            }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
    }

    // MARK: - Блокировка

    private func lock() {
        withAnimation(Motion.spring) {
            locked = true
            controlsVisible = false
        }
        flashLockHint()
    }

    private var lockOverlay: some View {
        VStack {
            Spacer()
            if lockHintVisible {
                Button {
                    withAnimation(Motion.spring) {
                        locked = false
                        lockHintVisible = false
                        controlsVisible = true
                    }
                    scheduleHide()
                } label: {
                    Label("Разблокировать", systemImage: "lock.open.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: .capsule)
                        .environment(\.colorScheme, .dark)
                }
                .buttonStyle(.pressable)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                .padding(.bottom, 40)
            }
        }
    }

    private func flashLockHint() {
        withAnimation(Motion.spring) { lockHintVisible = true }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(Motion.spring) { lockHintVisible = false }
        }
    }

    // MARK: - Картинка в картинке

    /// Пока видео в окошке, здесь — подсказка и кнопка вернуть его.
    private var pipOverlay: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "pip")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Palette.accentSoft)
                    .symbolEffect(.pulse, isActive: video.pictureInPicture.isStarting)
                Text(video.pictureInPicture.isStarting ? "Открываем окошко…" : "Видео в окошке")
                    .font(.title3.weight(.bold))
                Text("Можно свернуть приложение или листать каталог — окошко останется поверх.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
                HStack(spacing: 12) {
                    Button { center.minimize() } label: {
                        Text("Свернуть")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(.white.opacity(0.12), in: .capsule)
                    }
                    Button { video.pictureInPicture.restore() } label: {
                        Label("Вернуть сюда", systemImage: "pip.exit")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(Palette.accentGradient, in: .capsule)
                    }
                }
                .buttonStyle(.pressable)
                .padding(.top, 6)
            }
            .foregroundStyle(.white)
        }
    }

    // MARK: - Заставка

    private func skipButton(_ title: String) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    center.skipSegment()
                } label: {
                    Label(title, systemImage: "forward.end.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: .capsule)
                        .overlay { Capsule().strokeBorder(Palette.accent.opacity(0.5)) }
                        .environment(\.colorScheme, .dark)
                }
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, controlsVisible ? 110 : 36)
        }
    }

    // MARK: - Следующая серия

    /// Отсчёт — только когда идут титры (по главам файла или по тому, где
    /// зритель жал «Следующая серия» в прошлых сериях). До этого — спокойная
    /// кнопка: финальная сцена не должна прерываться таймером.
    private var nextPhase: SegmentGuide.NextPhase {
        nextCancelled ? .hidden : center.nextPhase
    }

    private func nextHint(_ next: NextUp) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    playNext()
                } label: {
                    HStack(spacing: 8) {
                        Text(next.label.map { "Далее: \($0)" } ?? "Следующая серия")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Palette.accentSoft)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: .capsule)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.15)) }
                    .environment(\.colorScheme, .dark)
                }
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, controlsVisible ? 110 : 36)
        }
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
                        Text(next.label ?? "С тем же переводом")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(nextStatus)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                            .contentTransition(.opacity)
                    }
                    Button {
                        playNext()
                    } label: {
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

    private var nextStatus: String {
        switch center.nextState {
        case .ready:
            let megabytes = center.nextBuffered >> 20
            return megabytes >= 8 ? "Готова · скачано \(megabytes) МБ" : "Готова — начнётся сразу"
        case .failed: return "Не нашли тем же переводом"
        case .idle, .preparing: return "Готовим…"
        }
    }

    /// Раздача застряла: плеер сам ищет другую того же перевода.
    private func rescueBanner(_ state: PlayerCenter.Rescue) -> some View {
        VStack {
            HStack(spacing: 10) {
                switch state {
                case .searching:
                    ProgressView().tint(.white).controlSize(.small)
                    Text("Раздача застряла — ищем другую с тем же переводом")
                case .switched:
                    Image(systemName: "arrow.triangle.swap").foregroundStyle(Palette.accentSoft)
                    Text("Переключились на живую раздачу")
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.warn)
                    Text("Живой раздачи с этим переводом не нашлось — ждём эту")
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: .capsule)
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 20)
            .padding(.top, controlsVisible ? 80 : 30)
            Spacer()
        }
        .allowsHitTesting(false)
    }

    /// Переход на следующую серию — поверх кадра, без закрытия плеера.
    private func switchingCurtain(_ label: String) -> some View {
        ZStack {
            Color.black.opacity(0.85).ignoresSafeArea()
            VStack(spacing: 14) {
                LoadingArc().frame(width: 40, height: 40)
                Text(label)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text(center.nextState == .ready ? "Начинаем" : "Находим серию и набираем буфер")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        nextCountdown = 10
        countdownTask = Task {
            while let left = nextCountdown, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 1)) { nextCountdown = left - 1 }
            }
            guard !Task.isCancelled else { return }
            stopCountdown()
            Task { await center.advance(byViewer: false) }
        }
    }

    private func stopCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        nextCountdown = nil
    }

    private func playNext() {
        stopCountdown()
        Task { await center.advance() }
    }

    // MARK: - Продолжение

    private func resumeNotice(_ position: TimeInterval) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 14) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Palette.accent)
                Text("Продолжаем с \(Self.format(position))")
                    .font(.subheadline.weight(.semibold))
                Button("С начала") { center.restartFromBeginning() }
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

    // MARK: - Видимость

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
        scheduleHide()
    }

    /// Прячет управление через несколько секунд, пока видео идёт.
    private func scheduleHide() {
        hideTask?.cancel()
        guard video.status == .playing else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, scrubbing == nil else { return }
            withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down))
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
