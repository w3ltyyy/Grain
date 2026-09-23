import SwiftUI
import WebKit
import GrainMetadata
import GrainLibrary

/// Заголовок раздела карточки.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.title3.weight(.bold))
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
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(highlighted ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(.primary))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: highlighted)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(highlighted ? Palette.accent : Palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        // Высота закреплена: у ShareLink своя разметка подписи, и без
        // этого его плитка выходила выше соседних.
        .frame(maxWidth: .infinity, minHeight: 66, maxHeight: 66)
        .background(Palette.surface, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(highlighted ? Palette.accent.opacity(0.5) : Palette.line)
        }
    }
}

/// Серия: кадр с прогрессом, номер, название, длительность и описание.
struct EpisodeCard: View {
    let episode: Episode
    let images: TMDBImages
    var progress: WatchProgress?

    private var isFinished: Bool { progress?.isFinished == true }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CatalogImage(url: images.url(episode.stillPath, .still))
                .frame(width: 132, height: 76)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay {
                    Image(systemName: isFinished ? "checkmark" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.ultraThinMaterial, in: .circle)
                        .environment(\.colorScheme, .dark)
                }
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.fraction > 0.01 {
                        ProgressBar(fraction: progress.fraction)
                            .padding(.horizontal, 7)
                            .padding(.bottom, 5)
                    }
                }
                .opacity(isFinished ? 0.55 : 1)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(episode.episodeNumber)")
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .foregroundStyle(Palette.onAccent)
                        .frame(minWidth: 20)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Palette.accentGradient, in: .capsule)
                    Text(episode.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                Text(meta)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.tertiary)
                if !episode.overview.isEmpty {
                    Text(episode.overview)
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Palette.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .contentShape(.rect)
    }

    private var meta: String {
        var parts: [String] = []
        if let runtime = episode.runtime, runtime > 0 { parts.append("\(runtime) мин") }
        if let date = episode.airDate, let formatted = Self.format(date) { parts.append(formatted) }
        if let progress, !progress.isFinished, let left = progress.remaining as TimeInterval?, left > 60 {
            parts.append("осталось \(Int(left / 60)) мин")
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

/// Встроенный плеер YouTube. Сообщает, когда видео реально пошло, — так
/// афиша плавно показывает трейлер только если он играет, а не чёрный
/// прямоугольник, когда YouTube недоступен.
struct YouTubePlayer: UIViewRepresentable {
    let key: String
    var muted = true
    var controls = false
    var onPlaying: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onPlaying: onPlaying) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: "state")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.loadHTMLString(html, baseURL: URL(string: "https://www.youtube-nocookie.com"))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "state")
        uiView.loadHTMLString("", baseURL: nil)
    }

    private var html: String {
        """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>html,body{margin:0;background:#000;height:100%;overflow:hidden}#p{position:absolute;inset:0;width:100%;height:100%}</style>
        </head><body><div id="p"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        function onYouTubeIframeAPIReady(){
          new YT.Player('p',{videoId:'\(key)',playerVars:{autoplay:1,mute:\(muted ? 1 : 0),controls:\(controls ? 1 : 0),playsinline:1,rel:0,modestbranding:1,loop:1,playlist:'\(key)',iv_load_policy:3},
            events:{onStateChange:function(e){if(e.data===1){window.webkit.messageHandlers.state.postMessage(1)}}}});
        }
        </script></body></html>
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
