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
    /// Панель поверх видео: озвучка и субтитры или «ещё».
    @State private var panel: PlayerPanelKind?
    /// Кадр подготовки поверх видео, пока оно не пошло.
    @State private var curtain = true
    /// Насколько плеер утянут пальцем вниз — к сворачиванию.
    @State private var dismissDrag: CGFloat = 0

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
                    // Открыта панель — кадр отступает назад.
                    .scaleEffect(panel == nil ? 1 : 0.96)
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: filled)
                    .animation(GMotion.grow, value: panel)
                    // Поверхность VLC — UIView и забирает касания себе, до
                    // жестов плеера они бы не доходили.
                    .allowsHitTesting(false)

                VolumeHost()
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)

                if curtain {
                    PlayerCurtain(url: model.images.url(
                        request.item?.backdropPath ?? request.item?.posterPath, .backdropLarge
                    ))
                    // Уходит наездом в кадр: будто камера въезжает в фильм.
                    .transition(.opacity.combined(with: .scale(scale: 1.12)))
                }

                gestureLayer(size: proxy.size)

                if isLoading, center.switchingTo == nil {
                    VStack(spacing: 14) {
                        // При показанном управлении ожидание рисует сама
                        // центральная кнопка, а подробности уходят под ряд
                        // кнопок — раньше дуга и «МБ/с» лежали под паузой.
                        if !controlsVisible || locked {
                            LoadingArc()
                                .frame(width: 54, height: 54)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                        // Пауза затянулась — показываем, что происходит с
                        // раздачей, и даём уйти на другую не дожидаясь.
                        // При показанном управлении скорость — в кольце на
                        // кнопке; здесь только когда кнопок нет.
                        if let info = center.stallInfo, !controlsVisible || locked {
                            Text(info)
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 34)
                                .playerChrome(.capsule)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                        if center.stallInfo != nil {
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
                    .offset(y: controlsVisible && !locked ? 120 : 0)
                    .animation(GMotion.grow, value: controlsVisible)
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

                if let panel, controlsVisible, !locked {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .contentShape(.rect)
                        .onTapGesture { closePanel() }
                        .transition(.opacity)
                    panelView(panel, request: request, size: proxy.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 14 + 44 + 10)
                        .padding(.trailing, 22)
                        .padding(.bottom, 24)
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
                                .foregroundStyle(GColor.warning)
                            Text("«\(mismatch.wanted)» в этой раздаче не нашлась — играет «\(mismatch.playing)». Сменить можно в меню субтитров и озвучки.")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.white)
                            Button { mismatchDismissed = true } label: {
                                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                            }
                        }
                        .padding(14)
                        .playerChrome(.rect(cornerRadius: 16, style: .continuous))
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
                            .playerChrome(.rect(cornerRadius: 16, style: .continuous))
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
            // Тянут вниз — плеер едет за пальцем и чуть уменьшается. Без
            // обрезки: слои выходят за безопасную зону, и она резала бы их.
            .scaleEffect(1 - min(dismissDrag, 500) / 2500, anchor: .top)
            .offset(y: dismissDrag)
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
            .animation(GMotion.grow, value: panel)
        }
        .statusBarHidden(!controlsVisible || locked)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: skipBurst?.tick)
        .sensoryFeedback(.selection, trigger: filled)
        .sensoryFeedback(.impact(weight: .medium), trigger: locked)
        .onAppear {
            initialBrightness = Brightness.level
            // Развернули из мини-плеера — видео уже идёт, занавес не нужен.
            curtain = !(video.status == .playing || video.status == .paused)
            scheduleHide()
        }
        .onChange(of: video.status) { _, status in
            if curtain, status == .playing || status == .paused || status == .failed {
                withAnimation(GMotion.cinematic) { curtain = false }
            }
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
                .presentationBackground(PlayerChrome.panel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showsCast) {
            CastSheet()
                .presentationDetents([.medium])
                .presentationBackground(PlayerChrome.panel)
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

    /// Вертикальный свайп: у левого края — яркость, у правого — громкость.
    /// Вниз от верхнего края или по середине — плеер едет за пальцем и
    /// сворачивается; отпустил рано — возвращается. Горизонтальные движения
    /// и касания у нижнего края, где живут системные жесты, не трогаются.
    private func adjustGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { drag in
                guard !locked, panel == nil else { return }
                if adjustStart == nil, isDismissDrag(drag, in: size) {
                    dismissDrag = max(0, drag.translation.height)
                    return
                }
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
                if dismissDrag > 0 {
                    if drag.translation.height > 120 || drag.predictedEndTranslation.height > 320 {
                        center.minimize()
                        Task {
                            try? await Task.sleep(for: .milliseconds(500))
                            dismissDrag = 0
                        }
                    } else {
                        withAnimation(GMotion.grow) { dismissDrag = 0 }
                    }
                }
                adjustStart = nil
                adjustHide = Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.3)) { adjust = nil }
                }
            }
    }

    /// Свайп вниз сворачивает, если начат у верхнего края или по середине
    /// экрана: края заняты яркостью и громкостью.
    private func isDismissDrag(_ drag: DragGesture.Value, in size: CGSize) -> Bool {
        if dismissDrag > 0 { return true }
        let downward = drag.translation.height > abs(drag.translation.width) * 1.3
        guard downward else { return false }
        let x = drag.startLocation.x / max(1, size.width)
        return drag.startLocation.y < size.height * 0.18 || (x > 0.3 && x < 0.7)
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
                            .fill(.white)
                            .frame(height: proxy.size.height * CGFloat(adjust.level))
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
            .playerChrome(.capsule)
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
        ChromeButton(symbol: "chevron.down", help: "Свернуть") { center.minimize() }
    }

    private var closeButton: some View {
        ChromeButton(symbol: "xmark", help: "Закрыть") { center.close() }
    }

    private func titleBlock(_ request: PlaybackRequest) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(request.title)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
            let details = [request.episodeLabel, request.voice].compactMap { $0 }.filter { !$0.isEmpty }
            if !details.isEmpty {
                Text(details.joined(separator: " · "))
                    .font(.gCaption)
                    .foregroundStyle(GColor.onImageSecondary)
                    .lineLimit(1)
            }
        }
    }

    /// Озвучка с субтитрами и «ещё» — каждая открывает свою панель,
    /// вырастающую из кнопки. Телевизор — отдельной кнопкой, только пока
    /// видео на нём: тогда его надо видеть.
    private var actionButtons: some View {
        HStack(spacing: 10) {
            if video.castingTo != nil {
                ChromeButton(symbol: "tv.inset.filled", help: "Телевизор") { showsCast = true }
                    .symbolEffect(.pulse)
            }
            ChromeButton(symbol: "captions.bubble", active: panel == .tracks, help: "Озвучка и субтитры") {
                togglePanel(.tracks)
            }
            ChromeButton(symbol: "ellipsis", active: panel == .more, help: "Ещё") {
                togglePanel(.more)
            }
        }
    }

    private func togglePanel(_ kind: PlayerPanelKind) {
        hideTask?.cancel()
        withAnimation(GMotion.grow) { panel = panel == kind ? nil : kind }
    }

    private func closePanel() {
        withAnimation(GMotion.grow) { panel = nil }
        scheduleHide()
    }

    /// Панель растёт из своей кнопки: правый край панели — у кнопки
    /// «Закрыть», точка роста — центр нажатой кнопки.
    @ViewBuilder
    private func panelView(_ kind: PlayerPanelKind, request: PlaybackRequest, size: CGSize) -> some View {
        let width = min(320, size.width - 44)
        // От правого края до центра кнопки: «Закрыть», промежуток, «Ещё»…
        let fromTrailing: CGFloat = kind == .more ? 44 + 10 + 22 : 44 + 10 + 44 + 10 + 22
        let anchor = UnitPoint(x: max(0, (width - fromTrailing) / width), y: -0.04)
        let maxHeight = max(200, size.height - 14 - 44 - 10 - 24)
        switch kind {
        case .tracks:
            PlayerPanel(anchor: anchor, width: width, maxHeight: maxHeight) {
                TracksPanel(video: video) {
                    closePanel()
                    showsSettings = true
                }
            }
        case .more:
            PlayerPanel(anchor: anchor, width: width, maxHeight: maxHeight) {
                MorePanel(
                    video: video, filled: $filled,
                    lock: { closePanel(); lock() },
                    pictureInPicture: PictureInPicture.isSupported && video.castingTo == nil && video.canPictureInPicture
                        ? { closePanel(); center.startPictureInPicture() } : nil,
                    cast: { closePanel(); showsCast = true }
                )
            }
        }
    }

    /// Крупно и уверенно: пауза — большой белый круг, перемотка — по бокам.
    private var centerButtons: some View {
        HStack(spacing: 40) {
            Button { skip(forward: false); scheduleHide() } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 64, height: 64)
                    .playerChrome(Circle())
            }
            .buttonStyle(.pressable(scale: 0.88))
            Button { video.togglePlay(); scheduleHide() } label: {
                ZStack {
                    if isLoading {
                        // Ждём данные — кнопка становится кольцом ожидания,
                        // в середине — с какой скоростью качается.
                        Circle().fill(PlayerChrome.fill)
                        LoadingArc().frame(width: 74, height: 74)
                        if let speed = center.stallSpeed {
                            VStack(spacing: 0) {
                                Text(Self.speedNumber(speed))
                                    .font(.system(size: 19, weight: .bold).monospacedDigit())
                                    .contentTransition(.numericText(value: speed))
                                Text("МБ/с")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            .foregroundStyle(.white)
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                            .animation(.smooth, value: speed)
                        }
                    } else {
                        Circle().fill(.white)
                        Image(systemName: video.status == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(Color(white: 0.07))
                            .contentTransition(.symbolEffect(.replace.downUp))
                    }
                }
                .frame(width: 88, height: 88)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                .animation(GMotion.grow, value: isLoading)
            }
            .buttonStyle(.pressable(scale: 0.9))
            .sensoryFeedback(.impact(weight: .medium), trigger: video.status == .playing)
            Button { skip(forward: true); scheduleHide() } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 64, height: 64)
                    .playerChrome(Circle())
            }
            .buttonStyle(.pressable(scale: 0.88))
        }
    }

    private var isLoading: Bool { video.status == .opening || video.status == .buffering }

    /// «2,4» — мегабайты в секунду одной цифрой после запятой.
    static func speedNumber(_ bytes: Double) -> String {
        let mb = bytes / 1_048_576
        return (mb >= 10 ? String(format: "%.0f", mb) : String(format: "%.1f", mb))
            .replacingOccurrences(of: ".", with: ",")
    }

    private var bottomBar: some View {
        VStack(spacing: 2) {
            PlayerScrubber(
                value: scrubbing ?? video.time,
                duration: video.duration,
                origin: video.time,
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

            HStack {
                Text(Self.format(scrubbing ?? video.time))
                Spacer()
                Text("−" + Self.format(max(0, video.duration - (scrubbing ?? video.time))))
            }
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    private var failure: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(GColor.warning)
            Text("Не удалось открыть видео")
                .font(.gHeadline)
            Text("Раздача могла перестать отдавать данные.")
                .font(.gCallout)
                .foregroundStyle(GColor.onImageSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: GSpace.s) {
                GButton("Ещё раз", symbol: "arrow.clockwise", variant: .glass) { center.retry() }
                if center.canFindAnotherSource {
                    GButton("Другая раздача", symbol: "arrow.triangle.swap", variant: .primary) { center.findAnotherSource() }
                }
            }
            GButton("Закрыть", variant: .ghost, size: .small) { center.close() }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(32)
    }

    private func castingBanner(_ target: CastTarget) -> some View {
        VStack(spacing: 12) {
            Image(systemName: target.isChromecast ? "tv.and.mediabox" : "tv")
                .font(.system(size: 44, weight: .ultraLight))
                .foregroundStyle(.white)
                .symbolEffect(.pulse)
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
                        .playerChrome(.capsule)
                }
                Spacer()
                AirPlayRoutePicker()
                    .frame(width: 44, height: 44)
                    .playerChrome(.circle)
                Button { center.minimize() } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .playerChrome(.circle)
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
                        .playerChrome(.capsule)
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
                    .font(.system(size: 44, weight: .ultraLight))
                    .foregroundStyle(.white)
                    .symbolEffect(.pulse, isActive: video.pictureInPicture.isStarting)
                Text(video.pictureInPicture.isStarting ? "Открываем окошко…" : "Видео в окошке")
                    .font(.title3.weight(.bold))
                Text("Можно свернуть приложение или листать каталог — окошко останется поверх.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
                HStack(spacing: GSpace.s) {
                    GButton("Свернуть", variant: .glass) { center.minimize() }
                    GButton("Вернуть сюда", symbol: "pip.exit", variant: .primary) { video.pictureInPicture.restore() }
                }
                .environment(\.colorScheme, .dark)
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
                        .playerChrome(.capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.22)) }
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
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .playerChrome(.capsule)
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
                        Text("Следующая серия")
                            .gEyebrowStyle(GColor.onImageSecondary)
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
                                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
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
                .playerChrome(.rect(cornerRadius: GRadius.xl, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: GRadius.xl, style: .continuous)
                        .strokeBorder(.white.opacity(0.16))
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
                    GSpinner(size: 14)
                    Text("Раздача застряла — ищем другую с тем же переводом")
                case .switched:
                    Image(systemName: "arrow.triangle.swap").foregroundStyle(GColor.positive)
                    Text("Переключились на живую раздачу")
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(GColor.warning)
                    Text("Живой раздачи с этим переводом не нашлось — ждём эту")
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .playerChrome(.capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 20)
            .padding(.top, controlsVisible ? 80 : 30)
            .transition(.move(edge: .top).combined(with: .opacity))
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
                    .foregroundStyle(GColor.onImageSecondary)
                Text("Продолжаем с \(Self.format(position))")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                Button("С начала") { center.restartFromBeginning() }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .underline()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .playerChrome(.capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
            .environment(\.colorScheme, .dark)
            .padding(.bottom, controlsVisible ? 120 : 40)
        }
        .foregroundStyle(.white)
    }

    // MARK: - Видимость

    private func toggleControls() {
        if panel != nil { closePanel(); return }
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
        scheduleHide()
    }

    /// Прячет управление через несколько секунд, пока видео идёт.
    private func scheduleHide() {
        hideTask?.cancel()
        guard video.status == .playing else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, scrubbing == nil, panel == nil else { return }
            withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
        }
    }

    static func format(_ seconds: TimeInterval) -> String { PlayerTime.format(seconds) }
}

// MARK: - Части

/// Вращающаяся белая дуга — ожидание данных.
private struct LoadingArc: View {
    @State private var spin = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
            .onAppear { spin = true }
    }
}
