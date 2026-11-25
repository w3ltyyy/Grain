import SwiftUI
import GrainIndexers

/// Источники раздач: список, добавление и краткая инструкция.
///
/// Показывается в настройках, при знакомстве и там, где без источника не
/// обойтись, — по «Смотреть», когда их ещё нет.
struct SourcesPanel: View {
    @Environment(AppModel.self) private var model
    /// Открыт сам по себе — листом или панелью, с крупным заголовком.
    var standalone = true

    @State private var address = ""
    @State private var key = ""
    @State private var adding = false
    @State private var error: String?
    @State private var health: [UUID: Bool] = [:]
    @State private var guide: Guide?

    private var sources: SourceStore { model.sources }

    var body: some View {
        if standalone {
            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.xl) {
                    Text("Источники")
                        .font(.system(size: 28, weight: .bold))
                        .tracking(-0.7)
                        .foregroundStyle(GColor.textPrimary)
                    content
                }
                .padding(.horizontal, GSpace.l + 4)
                .padding(.top, GSpace.xl + 4)
                .padding(.bottom, GSpace.xl)
            }
            .scrollIndicators(.hidden)
            .background(GColor.surface)
            .presentationBackground(GColor.surface)
            .presentationDragIndicator(.visible)
            .closableSheet(width: 560, height: 680)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: GSpace.xl) {
            if !sources.list.isEmpty { list }
            form
            instructions
            Text("Grain не содержит и не распространяет материалы. Используйте источники и материалы, на которые у вас есть права.")
                .font(.system(size: 13))
                .foregroundStyle(GColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(GMotion.snappy, value: sources.list)
        .animation(GMotion.snappy, value: error)
        .animation(GMotion.snappy, value: guide)
        .task(id: sources.list.map(\.id)) { await check() }
    }

    // MARK: - Список

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(sources.list) { source in
                HStack(spacing: GSpace.m) {
                    ZStack {
                        Circle().fill(GColor.textPrimary.opacity(0.1))
                        Image(systemName: Self.symbol(source.kind))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GColor.textPrimary)
                    }
                    .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GColor.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if let ok = health[source.id], source.isEnabled {
                                Circle().fill(ok ? GColor.positive : GColor.warning).frame(width: 7, height: 7)
                            }
                            Text(status(source))
                                .font(.system(size: 14))
                                .foregroundStyle(GColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: GSpace.s)
                    Toggle("", isOn: Binding(get: { source.isEnabled }, set: { sources.setEnabled(source, $0) }))
                        .toggleStyle(.grain)
                        .fixedSize()
                        .accessibilityLabel(source.name)
                    Menu {
                        Button("Удалить", systemImage: "trash", role: .destructive) { sources.remove(source) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(GColor.textSecondary)
                            .frame(width: 34, height: 34)
                            .contentShape(.circle)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.pressable(scale: 0.9))
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Действия")
                }
                .padding(.horizontal, GSpace.m)
                .padding(.vertical, GSpace.s + 2)
            }
        }
        .padding(.vertical, 4)
        .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
    }

    private func status(_ source: SourceConfig) -> String {
        if source.isEnabled, health[source.id] == false { return String(localized: "Не отвечает") }
        // Адрес нужен, только когда названия совпали.
        let ambiguous = sources.list.contains { $0.id != source.id && $0.name == source.name && $0.kind == source.kind }
        return ambiguous ? "\(source.kind.label) · \(source.host)" : source.kind.label
    }

    private static func symbol(_ kind: SourceConfig.Kind) -> String {
        switch kind {
        case .jacred: "magnifyingglass"
        case .torznab: "point.3.connected.trianglepath.dotted"
        case .stremio: "puzzlepiece.extension.fill"
        }
    }

    private func check() async {
        await withTaskGroup(of: (UUID, Bool).self) { group in
            for source in sources.enabled {
                guard let indexer = source.indexer(apiKey: sources.key(for: source), session: AppNetwork.session) else { continue }
                group.addTask { (source.id, await indexer.health().isReachable) }
            }
            for await (id, ok) in group { withAnimation(GMotion.fade) { health[id] = ok } }
        }
    }

    // MARK: - Добавление

    private var form: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text("Новый источник")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
            GTextField(String(localized: "Адрес"), text: $address, symbol: "link") { add() }
                .urlEntry()
            GTextField(String(localized: "Ключ доступа, если требуется"), text: $key, symbol: "key.fill") { add() }
                .urlEntry()
            if let error {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            GButton(String(localized: "Добавить"), variant: .primary, size: .large, fullWidth: true, isLoading: adding) { add() }
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() {
        guard !adding else { return }
        error = nil
        adding = true
        Task {
            defer { adding = false }
            do {
                let found = try await SourceProbe(session: AppNetwork.session).detect(address, apiKey: key)
                sources.add(found)
                address = ""
                key = ""
            } catch let failure as SourceProbe.Failure {
                error = failure.message
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: - Инструкция

    private enum Guide: String, CaseIterable, Identifiable {
        case jackett, prowlarr, stremio, jacred

        var id: String { rawValue }

        var title: String {
            switch self {
            case .jackett: "Jackett"
            case .prowlarr: "Prowlarr"
            case .stremio: "Stremio"
            case .jacred: "JacRed"
            }
        }

        var steps: [LocalizedStringKey] {
            switch self {
            case .jackett: [
                "Установите Jackett на компьютер или сервер и добавьте в нём нужные индексаторы.",
                "Укажите адрес Jackett, например **http://192.168.1.10:9117**.",
                "Скопируйте **API Key** из правого верхнего угла страницы Jackett в поле ключа.",
            ]
            case .prowlarr: [
                "Добавьте индексатор в Prowlarr и откройте его сведения.",
                "Скопируйте **Torznab Url** в поле адреса.",
                "Скопируйте ключ из раздела **Settings → General → API Key**.",
            ]
            case .stremio: [
                "Откройте страницу дополнения, которое отдаёт торренты.",
                "Скопируйте ссылку, оканчивающуюся на **manifest.json**.",
                "Вставьте её в поле адреса. Ключ не нужен.",
            ]
            case .jacred: [
                "Разверните собственный сервер JacRed или возьмите адрес сервера, которым пользуетесь.",
                "Вставьте адрес. Ключ нужен, только если сервер закрыт.",
            ]
            }
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text("Как добавить")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
            FlowLayout(spacing: GSpace.s) {
                ForEach(Guide.allCases) { item in
                    GChip(item.title, isSelected: guide == item) { guide = guide == item ? nil : item }
                }
            }
            if let guide {
                VStack(alignment: .leading, spacing: GSpace.m) {
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: GSpace.m) {
                            Text("\(index + 1)")
                                .font(.system(size: 15, weight: .bold).monospacedDigit())
                                .foregroundStyle(GColor.textPrimary)
                                .frame(width: 26, height: 26)
                                .background(GColor.textPrimary.opacity(0.1), in: .circle)
                            Text(step)
                                .font(.system(size: 15))
                                .foregroundStyle(GColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(GSpace.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
                .transition(.opacity.combined(with: .offset(y: -6)))
                .id(guide)
            }
        }
    }
}

/// Подтверждение источника из ссылки: страница в браузере не должна
/// добавлять его молча.
struct SourceLinkPrompt: ViewModifier {
    let model: AppModel
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .alert("Добавить источник?", isPresented: Binding(
                get: { model.pendingSource != nil },
                set: { if !$0 { model.pendingSource = nil } }
            ), presenting: model.pendingSource) { pending in
                Button("Добавить") {
                    Task {
                        do {
                            let found = try await SourceProbe(session: AppNetwork.session).detect(pending.address, apiKey: pending.key)
                            model.sources.add(found, name: pending.name, trackers: pending.trackers)
                        } catch let error as SourceProbe.Failure {
                            failure = error.message
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: { pending in
                Text(pending.address)
            }
            .alert("Источник не добавлен", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") {}
            } message: {
                Text(failure ?? "")
            }
    }
}
