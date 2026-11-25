import SwiftUI
import WebKit
import GrainMetadata
import GrainLibrary

/// Заголовок раздела карточки.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.gSection)
            .tracking(-0.3)
            .foregroundStyle(GColor.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Плитка второстепенного действия: иконка над подписью.
struct ActionTile: View {
    let title: String
    let systemImage: String
    var highlighted = false
    var dimmed = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ActionTileLabel(title: title, systemImage: systemImage, highlighted: highlighted)
                .opacity(dimmed ? 0.4 : 1)
        }
        .buttonStyle(.pressable)
    }
}

struct ActionTileLabel: View {
    let title: String
    let systemImage: String
    var highlighted = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: highlighted)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(highlighted ? GColor.textPrimary : GColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        // Высота закреплена: у ShareLink своя разметка подписи, и без
        // этого его плитка выходила выше соседних.
        .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62)
        .background(highlighted ? GColor.raised : GColor.surface, in: .rect(cornerRadius: GRadius.l, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: GRadius.l, style: .continuous)
                .strokeBorder(highlighted ? GColor.hairlineStrong : GColor.hairline)
        }
        .hoverLift(1.02)
    }
}

/// Серия кадром 16:9 в ленте: номер на кадре, полоса просмотра, галочка у
/// досмотренной; под кадром — название, длительность и две строки сюжета.
struct EpisodeCard: View {
    let episode: Episode
    let images: TMDBImages
    var progress: WatchProgress?
    var isNext = false

    private var isFinished: Bool { progress?.isFinished == true }
    static var width: CGFloat { GPlatform.isMac ? 300 : 260 }

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            CatalogImage(url: images.url(episode.stillPath, .still))
                .frame(width: Self.width, height: Self.width * 9 / 16)
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    Text("\(episode.episodeNumber)")
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.bottom, progress.map { !$0.isFinished && $0.fraction > 0.01 } == true ? 14 : 8)
                }
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.fraction > 0.01 {
                        GProgressBar(progress.fraction, tint: .white, track: .white.opacity(0.3), height: 4)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isFinished {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .black))
                            .foregroundStyle(Color(white: 0.07))
                            .frame(width: 26, height: 26)
                            .background(.white, in: .circle)
                            .padding(8)
                    } else if isNext {
                        Text("Дальше")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(white: 0.07))
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(.white, in: .capsule)
                            .padding(8)
                    }
                }
                .clipShape(.rect(cornerRadius: GRadius.l, style: .continuous))
                .opacity(isFinished ? 0.6 : 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(episode.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(1)
                Text(episode.overview.isEmpty ? " " : episode.overview)
                    .font(.system(size: 13))
                    .foregroundStyle(GColor.textSecondary)
                    .lineLimit(2, reservesSpace: true)
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .hoverLift(1.02)
        .contentShape(.rect)
    }

    private var meta: String {
        var parts: [String] = []
        if let runtime = episode.runtime, runtime > 0 { parts.append("\(runtime) мин") }
        if let date = episode.airDate, let formatted = Self.format(date) { parts.append(formatted) }
        if let progress, !progress.isFinished, progress.remaining > 60 {
            parts.append("осталось \(Int(progress.remaining / 60)) мин")
        }
        return parts.joined(separator: " · ")
    }

    private static func format(_ iso: String) -> String? {
        let input = DateFormatter()
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: iso) else { return nil }
        let output = DateFormatter()
        output.locale = Locale(identifier: "ru")
        output.dateFormat = "d MMM yyyy"
        return output.string(from: date)
    }
}

/// Сезоны капсулами со светлой плашкой, которая переезжает; досмотренный
/// сезон — с галочкой.
struct SeasonPicker: View {
    let seasons: [SeasonSummary]
    @Binding var selection: Int
    /// Поля экрана: лента заходит под них до самого края.
    var inset: CGFloat = GSpace.gutter
    let finished: (Int) -> Bool
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: GSpace.s) {
                    ForEach(seasons) { season in
                        let selected = season.seasonNumber == selection
                        Button {
                            withAnimation(GMotion.snappy) { selection = season.seasonNumber }
                        } label: {
                            HStack(spacing: 5) {
                                if finished(season.seasonNumber) {
                                    Image(systemName: "checkmark").font(.system(size: 11, weight: .black))
                                }
                                Text("Сезон \(season.seasonNumber)")
                                    .font(.system(size: 14, weight: .semibold))
                                    .fixedSize()
                            }
                            .foregroundStyle(selected ? GColor.onPrimary : GColor.textSecondary)
                            .padding(.horizontal, 15)
                            .frame(minHeight: GPlatform.isMac ? 32 : 36)
                            .background(selected ? GColor.primaryFill : GColor.raised, in: .capsule)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(.pressable(scale: 0.95))
                        .id(season.seasonNumber)
                    }
                }
                .padding(.horizontal, inset)
            }
            .padding(.horizontal, -inset)
            .scrollIndicators(.hidden)
            .horizontalScrollRegion()
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .sensoryFeedback(.selection, trigger: selection)
        }
    }
}

// MARK: - Трейлер

/// Трейлер с YouTube во встроенном плеере. Если YouTube недоступен,
/// рядом кнопка открыть его в приложении или браузере.
struct TrailerSheet: View {
    let trailer: Trailer
    let title: String

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ТРЕЙЛЕР")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(Palette.accentSoft)
                Text(title)
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)

            YouTubePlayer(key: trailer.key, muted: false, controls: true)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 12)

            Button {
                openURL(trailer.watchURL)
            } label: {
                Label("Открыть в YouTube", systemImage: "arrow.up.right.square")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }
}

/// Встроенный плеер YouTube.
///
/// Два режима. С управлением — обычный встроенный плеер для листа
/// трейлера. Без управления — фон афиши: страница плеера открывается
/// напрямую, и в неё подкладываются стили, прячущие кнопки и заголовок
/// YouTube, — параметр `controls=0` мобильный YouTube не соблюдает. В обоих
/// режимах плеер сообщает, когда видео реально пошло: недоступный YouTube
/// не должен подменить кадр чёрным прямоугольником.
struct YouTubePlayer {
    let key: String
    var muted = true
    var controls = false
    var onPlaying: (() -> Void)? = nil

    @MainActor func makeCoordinator() -> Coordinator { Coordinator(onPlaying: onPlaying) }

    @MainActor
    fileprivate func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(coordinator, name: "state")
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.watcher(hideChrome: !controls),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        let web = WKWebView(frame: .zero, configuration: configuration)
        #if os(iOS)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        #else
        web.underPageBackgroundColor = .black
        #endif

        let parameters = "autoplay=1&mute=\(muted ? 1 : 0)&controls=\(controls ? 1 : 0)&playsinline=1"
            + "&rel=0&modestbranding=1&iv_load_policy=3&loop=1&playlist=\(key)"
        var request = URLRequest(url: URL(string: "https://www.youtube.com/embed/\(key)?\(parameters)")!)
        // Без адреса страницы-источника YouTube отказывается играть встроенно.
        request.setValue("https://grain.app/", forHTTPHeaderField: "Referer")
        web.load(request)
        return web
    }

    @MainActor
    fileprivate static func dismantle(_ web: WKWebView) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "state")
        web.loadHTMLString("", baseURL: nil)
    }

    /// Сообщает о старте видео и, для фона, прячет всё, кроме картинки.
    private static func watcher(hideChrome: Bool) -> String {
        let css = hideChrome ? """
        .ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-pause-overlay,
        .ytp-watermark,.ytp-large-play-button,.ytp-spinner,.ytp-cued-thumbnail-overlay,.ytp-paid-content-overlay,
        .ytmCuedOverlayHost,.player-controls-middle,.player-controls-top,.player-controls-bottom,
        .ytp-show-cards-title,.ytp-ce-element,.ytp-endscreen-content,.ytp-player-content,
        .ytp-impression-link,.ytp-youtube-button{display:none!important;opacity:0!important}
        video{object-fit:cover!important}
        """ : ""
        return """
        (function(){
          var css = `\(css)`;
          if (css) { var s=document.createElement('style'); s.textContent=css; document.documentElement.appendChild(s); }
          var sent=false;
          function hook(){
            var v=document.querySelector('video');
            if(!v){ setTimeout(hook,300); return; }
            v.muted = \(hideChrome ? "true" : "v.muted");
            v.addEventListener('playing', function(){
              if(!sent){ sent=true; window.webkit.messageHandlers.state.postMessage(1); }
            });
            if(!v.paused && !sent){ sent=true; window.webkit.messageHandlers.state.postMessage(1); }
          }
          hook();
        })();
        """
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onPlaying: (() -> Void)?

        init(onPlaying: (() -> Void)?) {
            self.onPlaying = onPlaying
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            onPlaying?()
        }
    }
}

#if os(iOS)
extension YouTubePlayer: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) { dismantle(uiView) }
}
#else
extension YouTubePlayer: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) { dismantle(nsView) }
}
#endif
