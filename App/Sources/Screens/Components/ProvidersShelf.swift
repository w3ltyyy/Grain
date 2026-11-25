import SwiftUI
import GrainMetadata

/// «Где посмотреть» — легальные сервисы в стране пользователя.
struct ProvidersShelf: View {
    let providers: WatchProviders
    let images: TMDBImages
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "Где посмотреть"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: GSpace.s) {
                    ForEach(providers.services.prefix(12)) { service in
                        Button { if let link = providers.link { openURL(link) } } label: {
                            HStack(spacing: GSpace.s + 2) {
                                RemoteImage(url: images.url(service.logoPath, .posterSmall))
                                    .frame(width: 44, height: 44)
                                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(service.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(GColor.textPrimary)
                                        .lineLimit(1)
                                    Text(access(service.access))
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(GColor.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(8)
                            .padding(.trailing, 8)
                            .background(GColor.surface, in: .rect(cornerRadius: 20, style: .continuous))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                        .disabled(providers.link == nil)
                    }
                }
            }
            .horizontalScrollRegion()
            .scrollClipDisabled()
        }
    }

    private func access(_ access: WatchProviders.Access) -> LocalizedStringKey {
        switch access {
        case .subscription: "Подписка"
        case .free: "Бесплатно"
        case .rent: "Аренда"
        case .buy: "Покупка"
        }
    }
}
