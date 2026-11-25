import SwiftUI
import GrainRelease
import GrainPlayer

/// Плеер над всем приложением: во весь экран или мини-плеером над
/// панелью вкладок. Цепляется к корневому `TabView`.
struct PlayerHost: ViewModifier {
    @Environment(AppModel.self) private var model

    private var center: PlayerCenter { model.player }

    func body(content: Content) -> some View {
        ZStack {
            content
                .modifier(MiniPlayerSlot(visible: center.isActive && center.mode == .mini))

            if center.isActive, center.mode == .full {
                PlayerScreen()
                    // Входит из кадра подготовки: тот же кадр проступает
                    // поверх и уходит наездом в видео. Уходит — вниз, к
                    // мини-плееру.
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.97)),
                        removal: .move(edge: .bottom).combined(with: .opacity)
                    ))
                    .zIndex(1)
            }
        }
        // Ход воспроизведения обрабатывается и в свёрнутом виде: позиция,
        // подготовка следующей серии, переход к ней. Время читает только
        // невидимый счётчик — иначе всё приложение перерисовывалось бы
        // на каждом тике видео.
        .background { PlaybackTicker() }
    }
}

private struct PlaybackTicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Color.clear
            .onChange(of: model.player.video.time) { model.player.tick() }
            .onChange(of: model.player.video.status) { model.player.tick() }
    }
}

/// Место мини-плеера. В iOS 26 — системный аксессуар панели вкладок, как
/// у «Музыки»: он сам ужимается при прокрутке. Раньше — плашка над панелью.
private struct MiniPlayerSlot: ViewModifier {
    let visible: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: visible) {
                MiniPlayer()
            }
        } else {
            content.overlay(alignment: .bottom) {
                if visible {
                    MiniPlayer()
                        .frame(height: 56)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 70)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }
}

/// Свёрнутый плеер: живой кадр, название фильма — не раздачи, — серия,
/// пауза и закрытие. Тап разворачивает.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var model

    private var center: PlayerCenter { model.player }

    var body: some View {
        if let request = center.request {
            HStack(spacing: 12) {
                VideoSurface(model: center.video)
                    .frame(width: 60, height: 34)
                    .clipShape(.rect(cornerRadius: 7, style: .continuous))
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let label = request.episodeLabel ?? request.voice.map(VoiceIdentity.display) {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    center.video.togglePlay()
                } label: {
                    Image(systemName: center.video.status == .playing ? "pause.fill" : "play.fill")
                        .font(.body.weight(.bold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 36, height: 36)
                }
                Button {
                    center.close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 36)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .foregroundStyle(.primary)
            .contentShape(.rect)
            .onTapGesture { center.expand() }
            .overlay(alignment: .bottom) {
                MiniProgress()
                    .padding(.horizontal, 14)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Тонкая полоска просмотренного по нижнему краю мини-плеера. Отдельный
/// вид: время меняется часто, и перерисовываться должна только она.
private struct MiniProgress: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let video = model.player.video
        GeometryReader { proxy in
            Capsule()
                .fill(Palette.accentGradient)
                .frame(width: proxy.size.width * (video.duration > 0 ? video.time / video.duration : 0), height: 4)
        }
        .frame(height: 4)
    }
}
