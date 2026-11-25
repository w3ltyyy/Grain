import SwiftUI
import GrainRelease
import AppKit
import GrainPlayer
import GrainLibrary

/// Плеер Grain для Mac — во всё окно, под мышь и клавиатуру.
///
/// Управление появляется, когда двигается мышь, и прячется вместе с
/// курсором, пока фильм идёт. Пробел — пауза, стрелки — перемотка и
/// громкость, F — на весь экран, N — следующая серия, S — пропустить
/// заставку. Щелчок по кадру — пауза, двойной — на весь экран.
struct MacPlayerView: View {
    @Environment(AppModel.self) private var model
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing: Double?
    @State private var showsSettings = false
    @State private var nextCancelled = false
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var mismatchDismissed = false
    @State private var flash: Flash?
    /// Окно во весь экран. Тогда сверху у macOS невидимая полоса — туда
    /// выезжают меню и заголовок окна, и щелчки в ней достаются ей, а не
    /// кнопкам плеера. Панель в этом режиме опускается ниже полосы.
    @State private var isFullScreen = false
    /// Панель поверх видео: озвучка с субтитрами (сверху) или скорость (снизу).
    @State private var panel: MacPanel?
    /// Кадр подготовки поверх видео, пока оно не пошло.
    @State private var curtain = true

    private enum MacPanel: Equatable { case tracks, rate }
    @FocusState private var focused: Bool

    private var center: PlayerCenter { model.player }
    private var video: VideoPlayerModel { center.video }

    /// Короткая подсказка по центру после нажатия клавиши.
    private struct Flash: Equatable {
        let symbol: String
        let text: String?
        let id = UUID()
    }

    var body: some View {
        ZStack {
            Color.black

            PictureInPictureLayer(pip: video.pictureInPicture)
                .allowsHitTesting(false)
            VideoSurface(model: video)
                .scaleEffect(panel == nil ? 1 : 0.97)
                .animation(GMotion.grow, value: panel)
                .allowsHitTesting(false)

            if curtain {
                PlayerCurtain(url: model.images.url(
                    center.request?.item?.backdropPath ?? center.request?.item?.posterPath, .backdropLarge
                ))
                .transition(.opacity.combined(with: .scale(scale: 1.12)))
            }

            // Щелчки по кадру: один — пауза, два — на весь экран. При
            // открытой панели щелчок мимо неё только закрывает её.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(count: 2) { if panel == nil { toggleFullScreen() } }
                .onTapGesture { panel == nil ? togglePlay() : closePanel() }

            if video.status == .opening || video.status == .buffering, center.switchingTo == nil {
                waiting
            }
            if video.status == .failed {
                failure
            }
            if let flash {
                flashView(flash)
                    .id(flash.id)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            chrome
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)

            if let panel, controlsVisible {
                panelView(panel)
            }

            overlays

            if video.pictureInPicture.isActive || video.pictureInPicture.isStarting {
                pipPlaceholder
            }
            if let label = center.switchingTo {
                curtain(label)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            focused = true
            curtain = !(video.status == .playing || video.status == .paused)
            reveal()
        }
        .onChange(of: video.status) { _, status in
            if curtain, status == .playing || status == .paused || status == .failed {
                withAnimation(GMotion.cinematic) { curtain = false }
            }
        }
        .onDisappear {
            hideTask?.cancel()
            countdownTask?.cancel()
            NSCursor.unhide()
        }
        .onContinuousHover { phase in
            if case .active = phase { reveal() }
        }
        .onKeyPress(phases: .down) { press in handle(press) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            withAnimation(GMotion.spring) { isFullScreen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            withAnimation(GMotion.spring) { isFullScreen = false }
        }
        .onAppear {
            isFullScreen = (NSApp.keyWindow ?? NSApp.mainWindow)?.styleMask.contains(.fullScreen) == true
        }
        .onChange(of: video.status) { reveal() }
        .onChange(of: center.request?.id) {
            nextCancelled = false
            mismatchDismissed = false
            stopCountdown()
        }
        .onChange(of: nextPhase == .countdown) { _, counting in
            counting ? startCountdown() : stopCountdown()
        }
        .animation(.easeInOut(duration: 0.25), value: controlsVisible)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: center.skipOffer?.label)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: nextPhase)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: center.rescue)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: flash)
        .animation(GMotion.grow, value: panel)
        .growingPanel(isPresented: $showsSettings, width: 460, height: 560) {
            PlaybackSettingsSheet()
                .environment(model)
                .closableSheet(width: 460, height: 560)
        }
    }

    // MARK: - Управление

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 24)
                .padding(.top, isFullScreen ? 44 : 18)
                .padding(.bottom, 40)
                .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
            bottomBar
                .padding(.horizontal, 24)
                .padding(.top, 50)
                .padding(.bottom, 20)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
        }
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 14) {
            ChromeButton(symbol: "chevron.down", size: 40, help: String(localized: "Свернуть плеер")) { center.minimize() }
            if let request = center.request {
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.title)
                        .font(.system(size: 18, weight: .semibold))
                        .tracking(-0.2)
                        .lineLimit(1)
                    let details = [request.episodeLabel, request.voice.map(VoiceIdentity.display)].compactMap { $0 }.filter { !$0.isEmpty }
                    if !details.isEmpty {
                        Text(details.joined(separator: " · "))
                            .font(.gCallout)
                            .foregroundStyle(GColor.onImageSecondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                ChromeButton(symbol: "captions.bubble", size: 40, active: panel == .tracks,
                             help: String(localized: "Озвучка и субтитры")) { togglePanel(.tracks) }
                if PictureInPicture.isSupported {
                    ChromeButton(symbol: "pip.enter", size: 40, help: String(localized: "Картинка в картинке")) { center.startPictureInPicture() }
                        .disabled(!video.canPictureInPicture)
                        .opacity(video.canPictureInPicture ? 1 : 0.45)
                }
                ChromeButton(symbol: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             size: 40, help: String(localized: "На весь экран (F)")) { toggleFullScreen() }
                ChromeButton(symbol: "xmark", size: 40, help: String(localized: "Закрыть плеер")) { center.close() }
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            MacScrubber(
                value: scrubbing ?? video.time,
                duration: video.duration,
                chapters: video.chapters,
                preview: video.scrubPreview,
                onChange: { scrubbing = $0; reveal(keep: true) },
                onCommit: {
                    if let target = scrubbing {
                        center.noteSeek(from: video.time, to: target)
                        video.seek(to: target)
                    }
                    scrubbing = nil
                    reveal()
                }
            )
            .frame(height: 30)

            HStack(spacing: 18) {
                HStack(spacing: 6) {
                    plainButton("gobackward.10", size: 18, help: String(localized: "Назад на 10 секунд (←)")) { skip(-10) }
                    Button { togglePlay() } label: {
                        Image(systemName: video.status == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(Color(white: 0.07))
                            .frame(width: 52, height: 52)
                            .background(.white, in: .circle)
                            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                    }
                    .buttonStyle(.pressable(scale: 0.9))
                    .help("Пауза (пробел)")
                    plainButton("goforward.10", size: 18, help: String(localized: "Вперёд на 10 секунд (→)")) { skip(10) }
                }

                (Text(Self.format(scrubbing ?? video.time)).foregroundStyle(.white)
                    + Text("  /  \(Self.format(video.duration))").foregroundStyle(.white.opacity(0.6)))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())

                Spacer(minLength: 8)

                if let info = center.stallInfo {
                    Text(info)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }

                rateMenu
                volumeControl

                if let next = center.request?.next {
                    GButton(next.label.map { String(localized: "Далее: \($0)") } ?? String(localized: "Следующая серия"), symbol: "forward.end.fill",
                            variant: .glass, size: .small) {
                        playNext(byViewer: true)
                    }
                    .help("Следующая серия (N)")
                }
            }
        }
    }

    /// Скорость — кнопкой с текущим значением; выбор вырастает панелью
    /// над ней.
    private var rateMenu: some View {
        Button { togglePanel(.rate) } label: {
            Text(video.rate == 1 ? "1×" : String(format: "%g×", video.rate))
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(panel == .rate ? Color(white: 0.07) : .white)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 34)
                .background(panel == .rate ? AnyShapeStyle(Color.white) : AnyShapeStyle(PlayerChrome.fill), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.pressable(scale: 0.92))
        .help("Скорость")
    }

    private func togglePanel(_ kind: MacPanel) {
        withAnimation(GMotion.grow) { panel = panel == kind ? nil : kind }
        reveal(keep: true)
    }

    private func closePanel() {
        withAnimation(GMotion.grow) { panel = nil }
        reveal()
    }

    /// Озвучка растёт вниз из своей кнопки в верхней панели, скорость —
    /// вверх из своей в нижней.
    @ViewBuilder
    private func panelView(_ kind: MacPanel) -> some View {
        switch kind {
        case .tracks:
            // Кнопка озвучки — первая в ряду из четырёх (или трёх без
            // «картинки в картинке») по 40 pt через 8.
            let buttons: CGFloat = PictureInPicture.isSupported ? 4 : 3
            let fromTrailing = 24 + (buttons - 1) * 48 + 20
            PlayerPanel(anchor: UnitPoint(x: max(0, (340 - fromTrailing) / 340), y: -0.04), width: 340, maxHeight: 460) {
                TracksPanel(video: video) {
                    closePanel()
                    showsSettings = true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, (isFullScreen ? 44 : 18) + 40 + 10)
            .padding(.trailing, 24)
        case .rate:
            PlayerPanel(anchor: UnitPoint(x: 0.5, y: 1.06), width: 300) {
                VStack(alignment: .leading, spacing: 6) {
                    PanelHeading(text: String(localized: "Скорость"))
                    RateRow(video: video)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.bottom, 20 + 52 + 12)
            .padding(.trailing, 24 + 110)
        }
    }

    private var volumeControl: some View {
        HStack(spacing: 8) {
            Button {
                video.setMuted(!video.isMuted)
            } label: {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 14, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 22)
            }
            .buttonStyle(.plain)
            .help("Звук (M)")
            GSlider(
                value: Binding(get: { Double(video.isMuted ? 0 : video.volume) }, set: { video.setVolume(Int($0)) }),
                in: 0...200
            )
            .tint(.white)
            .frame(width: 96)
        }
    }

    private var volumeSymbol: String {
        if video.isMuted || video.volume == 0 { return "speaker.slash.fill" }
        if video.volume < 70 { return "speaker.wave.1.fill" }
        if video.volume <= 110 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    // MARK: - Плашки поверх кадра

    @ViewBuilder
    private var overlays: some View {
        // Пропустить заставку или краткое содержание.
        if let offer = center.skipOffer {
            pill(offer.label, symbol: "forward.end.fill", accent: true) { center.skipSegment() }
                .help("S")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 28)
                .padding(.bottom, controlsVisible ? 128 : 36)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }

        if let next = center.request?.next {
            switch nextPhase {
            case .countdown:
                nextCard(next)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 28)
                    .padding(.bottom, controlsVisible ? 128 : 36)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .hint:
                pill(next.label.map { String(localized: "Далее: \($0)") } ?? String(localized: "Следующая серия"), symbol: "chevron.right", accent: false) {
                    playNext(byViewer: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 28)
                .padding(.bottom, controlsVisible ? 128 : 36)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            case .hidden:
                EmptyView()
            }
        }

        VStack(spacing: 10) {
            if let state = center.rescue {
                banner(rescueText(state), symbol: state == .failed ? "exclamationmark.circle.fill" : "arrow.triangle.swap",
                       busy: state == .searching)
            }
            if let message = center.nextError {
                banner(message, symbol: "exclamationmark.circle.fill", busy: false)
            }
            if let mismatch = video.voiceMismatch, !mismatchDismissed {
                banner(String(localized: "«\(mismatch.wanted)» в этой раздаче не нашлась — играет «\(mismatch.playing)». Сменить можно в меню озвучки."),
                       symbol: "waveform.badge.exclamationmark", busy: false)
                    .task(id: mismatch.wanted) {
                        try? await Task.sleep(for: .seconds(10))
                        mismatchDismissed = true
                    }
            }
            if let position = center.resumeBanner {
                HStack(spacing: 14) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.white)
                    Text("Продолжаем с \(Self.format(position))")
                        .font(.callout.weight(.semibold))
                    Button("С начала") { center.restartFromBeginning() }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.bold))
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .playerChrome(.capsule)
                .environment(\.colorScheme, .dark)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, controlsVisible ? 92 : 28)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func rescueText(_ state: PlayerCenter.Rescue) -> String {
        switch state {
        case .searching: String(localized: "Раздача застряла — ищем другую с тем же переводом")
        case .switched: String(localized: "Переключились на живую раздачу")
        case .failed: String(localized: "Живой раздачи с этим переводом не нашлось — ждём эту")
        }
    }

    private var nextPhase: SegmentGuide.NextPhase {
        nextCancelled ? .hidden : center.nextPhase
    }

    private func nextCard(_ next: NextUp) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Следующая серия")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                Text(next.label ?? nextStatus)
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(1)
                if next.label != nil {
                    Text(nextStatus)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Button {
                playNext(byViewer: true)
            } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: CGFloat(countdown ?? 10) / 10)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                }
                .frame(width: 50, height: 50)
            }
            .buttonStyle(.plain)
            Button {
                nextCancelled = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.12), in: .circle)
            }
            .buttonStyle(.plain)
            .help("Досмотреть титры")
        }
        .foregroundStyle(.white)
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.vertical, 14)
        .playerChrome(.rect(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var nextStatus: String {
        switch center.nextState {
        case .ready:
            let megabytes = center.nextBuffered >> 20
            return megabytes >= 8 ? String(localized: "Готова · \(megabytes) МБ") : String(localized: "Готова")
        case .failed: return String(localized: "Нет в этом переводе")
        case .idle, .preparing: return String(localized: "Подготовка")
        }
    }

    private var waiting: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            if let info = center.stallInfo {
                Text(info)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.45), in: .capsule)
                if center.canFindAnotherSource, center.rescue == nil {
                    Button {
                        center.findAnotherSource()
                    } label: {
                        Label("Другая раздача", systemImage: "arrow.triangle.swap")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(.white.opacity(0.16), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .animation(.snappy, value: center.stallInfo)
    }

    private var failure: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(GColor.warning)
            Text("Не удалось открыть видео")
                .font(.title3.weight(.bold))
            Text("Раздача могла перестать отдавать данные.")
                .foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 10) {
                Button("Ещё раз") { center.retry() }
                    .buttonStyle(.bordered)
                if center.canFindAnotherSource {
                    Button("Другая раздача") { center.findAnotherSource() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Закрыть") { center.close() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .foregroundStyle(.white)
        .padding(32)
        .playerChrome(.rect(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var pipPlaceholder: some View {
        ZStack {
            Color.black
            VStack(spacing: 14) {
                Image(systemName: "pip")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Color.white)
                    .symbolEffect(.pulse, isActive: video.pictureInPicture.isStarting)
                Text(video.pictureInPicture.isStarting ? "Открываем окошко…" : "Видео в окошке")
                    .font(.title3.weight(.bold))
                Button {
                    video.pictureInPicture.restore()
                } label: {
                    Label("Вернуть сюда", systemImage: "pip.exit")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .foregroundStyle(.white)
        }
    }

    private func curtain(_ label: String) -> some View {
        ZStack {
            Color.black.opacity(0.88)
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text(label)
                    .font(.title2.weight(.bold))
                Text(center.nextState == .ready ? "Начинаем" : "Находим серию и набираем буфер")
                    .foregroundStyle(.white.opacity(0.6))
            }
            .foregroundStyle(.white)
        }
        .transition(.opacity)
    }

    private func flashView(_ flash: Flash) -> some View {
        VStack(spacing: 6) {
            Image(systemName: flash.symbol)
                .font(.system(size: 30, weight: .semibold))
            if let text = flash.text {
                Text(text)
                    .font(.callout.weight(.semibold).monospacedDigit())
            }
        }
        .foregroundStyle(.white)
        .frame(minWidth: 96, minHeight: 96)
        .padding(.horizontal, 14)
        .playerChrome(.rect(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Детали

    private func banner(_ text: String, symbol: String, busy: Bool) -> some View {
        HStack(spacing: 10) {
            if busy {
                GSpinner(size: 14)
            } else {
                Image(systemName: symbol).foregroundStyle(.white)
            }
            Text(text)
                .font(.system(size: 13.5, weight: .semibold))
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .frame(maxWidth: 560)
        .playerChrome(.capsule)
        .transition(.move(edge: .top).combined(with: .opacity))
        .environment(\.colorScheme, .dark)
    }

    private func pill(_ title: String, symbol: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .playerChrome(.capsule)
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
    }

    private func roundButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        GIconButton(symbol, variant: .glass, help: help, action: action)
    }

    /// Кнопка внутри стеклянной капсулы: без своей подложки, подсветка —
    /// только под курсором.
    private func capsuleButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(PlayerHoverStyle())
        .help(help)
    }

    private func plainButton(_ symbol: String, size: CGFloat, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 38, height: 38)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerHoverStyle())
        .help(help)
    }

    // MARK: - Действия

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .space:
            togglePlay()
        case .leftArrow:
            skip(press.modifiers.contains(.shift) ? -60 : -10)
        case .rightArrow:
            skip(press.modifiers.contains(.shift) ? 60 : 10)
        case .upArrow:
            changeVolume(by: 10)
        case .downArrow:
            changeVolume(by: -10)
        case .escape:
            if panel != nil { closePanel(); return .handled }
            if isFullScreen { toggleFullScreen() } else { center.minimize() }
        default:
            switch press.characters.lowercased() {
            case "f", "а": toggleFullScreen()
            case "m", "ь":
                video.setMuted(!video.isMuted)
                show(Flash(symbol: video.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", text: nil))
            case "n", "т":
                if center.request?.next != nil { playNext(byViewer: true) } else { return .ignored }
            case "s", "ы":
                if center.skipOffer != nil { center.skipSegment() } else { return .ignored }
            default:
                return .ignored
            }
        }
        reveal()
        return .handled
    }

    private func togglePlay() {
        let willPlay = video.status != .playing
        video.togglePlay()
        show(Flash(symbol: willPlay ? "play.fill" : "pause.fill", text: nil))
        reveal()
    }

    private func skip(_ seconds: TimeInterval) {
        let origin = video.time
        video.skip(by: seconds)
        center.noteSeek(from: origin, to: max(0, origin + seconds))
        show(Flash(symbol: seconds > 0 ? "goforward" : "gobackward", text: String(localized: "\(seconds > 0 ? "+" : "−")\(Int(abs(seconds))) с")))
    }

    private func changeVolume(by delta: Int) {
        video.setVolume(video.volume + delta)
        show(Flash(symbol: volumeSymbol, text: "\(video.volume)%"))
    }

    private func show(_ value: Flash) {
        flash = value
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            if flash == value { flash = nil }
        }
    }

    private func playNext(byViewer: Bool) {
        stopCountdown()
        Task { await center.advance(byViewer: byViewer) }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        countdown = 10
        countdownTask = Task {
            while let left = countdown, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 1)) { countdown = left - 1 }
            }
            guard !Task.isCancelled else { return }
            playNext(byViewer: false)
        }
    }

    private func stopCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    /// Показать управление; пока фильм идёт, через три секунды без
    /// движения мыши оно уходит вместе с курсором.
    private func reveal(keep: Bool = false) {
        if !controlsVisible { controlsVisible = true }
        NSCursor.unhide()
        hideTask?.cancel()
        guard !keep else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, video.status == .playing, scrubbing == nil, panel == nil else { return }
            controlsVisible = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    private func toggleFullScreen() {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.toggleFullScreen(nil)
    }

    static func format(_ seconds: TimeInterval) -> String { PlayerTime.format(seconds) }
}

// MARK: - Кнопка под курсором

/// Кнопка плеера без подложки: под курсором — мягкий круг, при нажатии —
/// проседание.
private struct PlayerHoverStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PlayerHoverLabel(configuration: configuration)
    }
}

private struct PlayerHoverLabel: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .background {
                Circle()
                    .fill(.white.opacity(configuration.isPressed ? 0.22 : hovering ? 0.12 : 0))
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(GMotion.snappy, value: configuration.isPressed)
            .animation(GMotion.fade, value: hovering)
            .onHover { hovering = $0 && isEnabled }
    }
}

// MARK: - Шкала

/// Шкала времени: главы файла отмечены зазорами, при наведении — время и
/// название главы под курсором, перетаскивание перематывает.
private struct MacScrubber: View {
    let value: Double
    let duration: Double
    let chapters: [PlayerChapter]
    let preview: ScrubPreview
    let onChange: (Double) -> Void
    let onCommit: () -> Void

    @State private var hover: CGFloat?
    @State private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fraction = duration > 0 ? max(0, min(1, value / duration)) : 0
            let active = hover != nil || dragging
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(height: active ? 10 : 5)
                if let hover, !dragging {
                    Capsule()
                        .fill(.white.opacity(0.18))
                        .frame(width: hover, height: active ? 10 : 5)
                }
                Capsule()
                    .fill(.white)
                    .frame(width: max(0, width * fraction), height: active ? 10 : 5)
                ForEach(Array(chapters.dropFirst().enumerated()), id: \.offset) { _, chapter in
                    if duration > 0 {
                        Rectangle()
                            .fill(.black.opacity(0.7))
                            .frame(width: 2, height: active ? 10 : 5)
                            .offset(x: width * chapter.start / duration - 1)
                    }
                }
                Circle()
                    .fill(.white)
                    .frame(width: active ? 16 : 0, height: active ? 16 : 0)
                    .shadow(color: .black.opacity(0.4), radius: 4)
                    .offset(x: width * fraction - (active ? 8 : 0))
                if let x = hover ?? (dragging ? width * fraction : nil), duration > 0 {
                    tooltip(at: x, width: width)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .debugHover)) { note in
                let x = width * (note.object as? Double ?? 0)
                hover = x
                preview.show(at: duration * x / max(1, width), duration: duration)
            }
            #endif
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let x = max(0, min(width, point.x))
                    hover = x
                    preview.show(at: duration * x / max(1, width), duration: duration)
                case .ended:
                    hover = nil
                    if !dragging { preview.hide() }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        let x = max(0, min(width, drag.location.x))
                        onChange(duration * x / max(1, width))
                        preview.show(at: duration * x / max(1, width), duration: duration)
                    }
                    .onEnded { _ in
                        dragging = false
                        if hover == nil { preview.hide() }
                        onCommit()
                    }
            )
        }
        .animation(.easeOut(duration: 0.15), value: hover != nil || dragging)
    }

    private func tooltip(at x: CGFloat, width: CGFloat) -> some View {
        let time = duration * x / max(1, width)
        let chapter = chapters.last { $0.start <= time }?.name
        let label = [MacPlayerView.format(time), chapter].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let size: CGFloat = preview.image == nil ? 100 : ScrubFrame.width
        return Color.clear
            .frame(width: size, height: 0)
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if let image = preview.image { ScrubFrame(image: image).transition(.opacity) }
                    Text(label)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .playerChrome(.capsule)
                }
                .fixedSize()
            }
            .offset(x: min(max(0, x - size / 2), max(0, width - size)), y: -18)
            .animation(GMotion.fade, value: preview.image == nil)
            .allowsHitTesting(false)
    }
}
