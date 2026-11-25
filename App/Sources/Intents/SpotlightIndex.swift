import CoreSpotlight
import Foundation
import GrainMetadata
import SwiftUI
import UniformTypeIdentifiers

/// Библиотека зрителя в Spotlight: что смотрел и что отложил.
///
/// Индексируется только тот, кто смотрит сейчас: при смене зрителя чужое
/// из поиска уходит.
@MainActor
enum SpotlightIndex {
    private static let domain = "library"
    private static let knownKey = "spotlightIndexed"
    /// Больше в поиске телефона ни к чему.
    private static let limit = 100
    private static var pending: Task<Void, Never>?

    /// Вызовы частые — индексация одна, чуть погодя.
    static func publish(model: AppModel) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        pending?.cancel()
        pending = Task { [weak model] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let model else { return }
            await write(model)
        }
    }

    private static func write(_ model: AppModel) async {
        let items = Array(model.libraryItems.prefix(limit))
        let known = UserDefaults.standard.dictionary(forKey: knownKey) as? [String: String] ?? [:]
        var current: [String: String] = [:]
        var fresh: [CSSearchableItem] = []
        for item in items {
            let key = "\(item.kind.rawValue):\(item.id)"
            // Подпись — чтобы не переиндексировать то, что не менялось.
            let signature = [item.title, item.posterPath ?? ""].joined(separator: "|")
            current[key] = signature
            guard known[key] != signature else { continue }
            fresh.append(await entry(item, key: key, model: model))
            if Task.isCancelled { return }
        }
        let gone = known.keys.filter { current[$0] == nil }
        let index = CSSearchableIndex.default()
        do {
            if !gone.isEmpty { try await index.deleteSearchableItems(withIdentifiers: gone) }
            if !fresh.isEmpty { try await index.indexSearchableItems(fresh) }
            UserDefaults.standard.set(current, forKey: knownKey)
            if !gone.isEmpty || !fresh.isEmpty { GrainShortcuts.updateAppShortcutParameters() }
        } catch {
            GrainLog.app.error("Spotlight: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func entry(_ item: MediaSummary, key: String, model: AppModel) async -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .movie)
        attributes.title = item.title
        attributes.displayName = item.title
        let entity = TitleEntity(item, model: model)
        attributes.contentDescription = entity.detail
        attributes.alternateNames = [item.originalTitle].filter { !$0.isEmpty && $0 != item.title }
        if let url = model.images.url(item.posterPath, .posterSmall),
           let (data, _) = try? await AppNetwork.session.data(from: url) {
            attributes.thumbnailData = data
        }
        attributes.associateAppEntity(entity, priority: 1)
        return CSSearchableItem(uniqueIdentifier: key, domainIdentifier: domain, attributeSet: attributes)
    }
}

extension View {
    /// Нажатие на найденное в Spotlight.
    func opensSpotlightResults(model: AppModel) -> some View {
        onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let key = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
            Task { @MainActor in
                if let item = await model.summary(forKey: key) { model.open(.title(item)) }
            }
        }
    }
}
