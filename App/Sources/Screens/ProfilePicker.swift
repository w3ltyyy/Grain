import SwiftUI
import GrainMetadata

/// Аватар зрителя кругом.
struct ProfileAvatar: View {
    let profile: ViewerProfile
    var size: CGFloat = 56

    var body: some View {
        ProfileLookView(look: profile.look, size: size)
    }
}

/// «Кто смотрит?» — зрители крупными кругами. Нажатие — переключиться;
/// долгое или карандаш — изменить имя и внешность.
struct ProfilePicker: View {
    /// Спрашиваем после привязки нового устройства.
    var firstTime = false
    @Environment(AppModel.self) private var model
    private var dismiss = DismissSurface()
    @State private var editing: Editing?
    @State private var detent = PresentationDetent.medium
    @State private var removing: ViewerProfile?

    init(firstTime: Bool = false) { self.firstTime = firstTime }

    private struct Editing: Identifiable {
        let id = UUID()
        let profile: ViewerProfile?
    }

    /// Что сделать, когда взрослый введёт PIN.
    @State private var afterPIN: AfterPIN?

    private enum AfterPIN {
        case choose(ViewerProfile)
        case edit(ViewerProfile?)
    }

    var body: some View {
        ZStack {
            if let afterPIN {
                PINGate {
                    withAnimation(GMotion.grow) {
                        self.afterPIN = nil
                        if case .edit(let profile) = afterPIN { editing = Editing(profile: profile) }
                    }
                    if case .choose(let profile) = afterPIN { commit(profile) }
                }
                .transition(.opacity)
            } else if let editing {
                ProfileEditor(profile: editing.profile) { created in
                    withAnimation(GMotion.grow) { self.editing = nil }
                    if let created { choose(created) }
                }
                .transition(.opacity)
            } else {
                list.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GColor.surface)
        .presentationBackground(GColor.surface)
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .closableSheet(width: 560, height: editing != nil || afterPIN != nil ? 660 : model.visibleProfiles.count > 3 ? 520 : 360)
        // Редактору мало половины экрана.
        .onChange(of: editing == nil && afterPIN == nil) { _, closed in detent = closed ? .medium : .large }
        .sensoryFeedback(.selection, trigger: model.activeProfile)
        .confirmationDialog("Удалить «\(removing?.displayName ?? "")»?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { profile in
            Button("Удалить вместе с историей", role: .destructive) {
                withAnimation(GMotion.snappy) { model.deleteProfile(profile.id) }
            }
        } message: { _ in
            Text("История и списки зрителя будут удалены на всех связанных устройствах.")
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                Text(firstTime ? "Кто смотрит на этом устройстве?" : "Кто смотрит?")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(GColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 132), spacing: GSpace.l, alignment: .top)],
                          alignment: .leading, spacing: GSpace.xl) {
                    ForEach(model.visibleProfiles) { profile in
                        profileButton(profile)
                    }
                    Button { edit(nil) } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "plus")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(GColor.textPrimary)
                                .frame(width: 88, height: 88)
                                .background(GColor.raised, in: .circle)
                            Text("Добавить")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(GColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable(scale: 0.94))
                }
            }
            .padding(GSpace.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Из детского профиля зрителей меняет только взрослый.
    private func edit(_ profile: ViewerProfile?) {
        withAnimation(GMotion.grow) {
            if model.isChild, model.guardian.isSet {
                afterPIN = .edit(profile)
            } else {
                editing = Editing(profile: profile)
            }
        }
    }

    private func profileButton(_ profile: ViewerProfile) -> some View {
        let active = profile.id == model.activeProfile
        return Button { choose(profile) } label: {
            VStack(spacing: 10) {
                ProfileAvatar(profile: profile, size: 88)
                    .overlay(alignment: .bottomTrailing) {
                        if active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .black))
                                .foregroundStyle(GColor.onPrimary)
                                .frame(width: 30, height: 30)
                                .background(GColor.primaryFill, in: .circle)
                                .transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                VStack(spacing: 2) {
                    Text(profile.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                        .lineLimit(1)
                    if let limit = profile.ageLimit {
                        Text(verbatim: "\(limit)+")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(GColor.textSecondary)
                    }
                    let elsewhere = model.sync.devices(watching: profile.id)
                    if !elsewhere.isEmpty {
                        Text(elsewhere.joined(separator: ", "))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(GColor.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(scale: 0.94))
        .contextMenu {
            Button("Изменить", systemImage: "pencil") { edit(profile) }
            // Из детского профиля удаляют через редактор — после PIN.
            if profile.id != ViewerProfile.main, !model.isChild {
                Button("Удалить", systemImage: "trash", role: .destructive) { removing = profile }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { edit(profile) } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(GColor.textPrimary)
                    .frame(width: 30, height: 30)
                    .background(GColor.raised, in: .circle)
            }
            .buttonStyle(.pressable(scale: 0.88))
            .accessibilityLabel("Изменить")
        }
    }

    private func choose(_ profile: ViewerProfile) {
        guard !model.needsPIN(toSwitchTo: profile) else {
            return withAnimation(GMotion.grow) { afterPIN = .choose(profile) }
        }
        commit(profile)
    }

    private func commit(_ profile: ViewerProfile) {
        withAnimation(GMotion.grow) { model.switchProfile(to: profile.id) }
        model.sync.asksWhoIsWatching = false
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            dismiss()
        }
    }
}

/// Имя и внешность зрителя. Новый сразу получает случайную.
struct ProfileEditor: View {
    /// `nil` — новый зритель.
    let profile: ViewerProfile?
    /// Созданный зритель или `nil`, если правили прежнего или передумали.
    let done: (ViewerProfile?) -> Void

    @Environment(AppModel.self) private var model
    @State private var name: String
    @State private var look: ProfileLook
    @State private var confirmRemoval = false
    @State private var rolls = 0
    @State private var ageLimit: Int?
    /// Экран PIN поверх правки: первый детский профиль или смена.
    @State private var settingPIN: SettingPIN?

    private enum SettingPIN { case first, change }

    init(profile: ViewerProfile?, done: @escaping (ViewerProfile?) -> Void) {
        self.profile = profile
        self.done = done
        _name = State(initialValue: profile.map { $0.hasDefaultName ? "" : $0.name } ?? "")
        _look = State(initialValue: profile?.look ?? .random())
        _ageLimit = State(initialValue: profile?.ageLimit)
    }

    var body: some View {
        if let settingPIN {
            PINSetup {
                withAnimation(GMotion.grow) { self.settingPIN = nil }
                if settingPIN == .first { store() }
            }
            .transition(.opacity)
        } else {
            form.transition(.opacity)
        }
    }

    /// Возраст: без ограничений или порог. Последнего взрослого ребёнком
    /// не сделать.
    @ViewBuilder
    private var ageSection: some View {
        if model.canBeChild(profile) || ageLimit != nil {
            section("Возраст") {
                VStack(alignment: .leading, spacing: GSpace.m) {
                    FlowLayout(spacing: GSpace.s) {
                        GChip(String(localized: "Любой"), isSelected: ageLimit == nil) { setLimit(nil) }
                        ForEach(AgeGate.limits, id: \.self) { limit in
                            GChip("\(limit)+", isSelected: ageLimit == limit) { setLimit(limit) }
                        }
                    }
                    if ageLimit != nil {
                        Text("Только фильмы и сериалы до этого возраста. Выход в другие профили и настройки — по PIN.")
                            .font(.system(size: 14))
                            .foregroundStyle(GColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if model.guardian.isSet {
                            GButton(String(localized: "Сменить PIN"), symbol: "lock.fill", variant: .secondary) {
                                withAnimation(GMotion.grow) { settingPIN = .change }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func setLimit(_ limit: Int?) {
        withAnimation(GMotion.snappy) { ageLimit = limit }
    }

    private var form: some View {
        ScrollView {
            VStack(spacing: GSpace.xl) {
                VStack(spacing: GSpace.l) {
                    ProfileLookView(look: look, size: 132)
                        .id(look)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    GButton(String(localized: "Случайный"), symbol: "dice.fill", variant: .secondary) {
                        rolls += 1
                        withAnimation(GMotion.snappy) { look = .random(avoiding: [look]) }
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: rolls)
                }
                .padding(.top, GSpace.s)

                GTextField(String(localized: "Имя"), text: $name) { save() }

                ageSection
                section("Значок") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 6)], spacing: 6) {
                        ForEach(ProfileLook.emojis, id: \.self) { emoji in
                            Button { withAnimation(GMotion.snappy) { look.emoji = emoji } } label: {
                                Text(emoji)
                                    .font(.system(size: 26))
                                    .frame(width: 46, height: 46)
                                    .background(look.emoji == emoji ? GColor.textPrimary.opacity(0.18) : .clear, in: .circle)
                                    .contentShape(.circle)
                            }
                            .buttonStyle(.pressable(scale: 0.86))
                        }
                    }
                }
                section("Цвет") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 6)], spacing: 6) {
                        ForEach(ProfileLook.colors.indices, id: \.self) { index in
                            Button { withAnimation(GMotion.snappy) { look.color = index } } label: {
                                Circle()
                                    .fill(ProfileLook.colors[index].ground)
                                    .frame(width: 40, height: 40)
                                    .overlay {
                                        if look.color == index {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 15, weight: .black))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 46, height: 46)
                            }
                            .buttonStyle(.pressable(scale: 0.86))
                        }
                    }
                }
                section("Фон") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 8)], spacing: 8) {
                        ForEach(0..<ProfileLook.patternCount, id: \.self) { index in
                            Button { withAnimation(GMotion.snappy) { look.pattern = index } } label: {
                                ProfileLookView(look: ProfileLook(emoji: "", pattern: index, color: look.color), size: 54)
                                    .overlay {
                                        if look.pattern == index {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 17, weight: .black))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.pressable(scale: 0.88))
                        }
                    }
                }
                if let profile {
                    if profile.id == ViewerProfile.main {
                        Text("Основного зрителя удалить нельзя.")
                            .font(.system(size: 13))
                            .foregroundStyle(GColor.textSecondary)
                    } else {
                        GButton(String(localized: "Удалить зрителя"), symbol: "trash.fill", variant: .destructive, size: .large, fullWidth: true) {
                            confirmRemoval = true
                        }
                    }
                }
            }
            .padding(GSpace.xl)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: GSpace.s) {
                GButton(String(localized: "Отмена"), variant: .secondary, size: .large, fullWidth: true) { done(nil) }
                GButton(profile == nil ? String(localized: "Создать") : String(localized: "Готово"), variant: .primary, size: .large, fullWidth: true) { save() }
            }
            .padding(.horizontal, GSpace.xl)
            .padding(.vertical, GSpace.m)
            .background {
                LinearGradient(
                    stops: [.init(color: GColor.surface.opacity(0), location: 0), .init(color: GColor.surface, location: 0.3)],
                    startPoint: .top, endPoint: .bottom
                )
                .padding(.top, -20)
                .ignoresSafeArea()
            }
        }
        .sensoryFeedback(.selection, trigger: look)
        .confirmationDialog("Удалить «\(profile?.displayName ?? "")»?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Удалить вместе с историей", role: .destructive) {
                if let profile { model.deleteProfile(profile.id) }
                done(nil)
            }
        } message: {
            Text("История и списки зрителя будут удалены на всех связанных устройствах.")
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(GColor.textPrimary)
            content()
                .padding(GSpace.m)
                .frame(maxWidth: .infinity)
                .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        // Первый детский профиль — сначала PIN: без него запирать нечем.
        if ageLimit != nil, !model.guardian.isSet {
            withAnimation(GMotion.grow) { settingPIN = .first }
        } else {
            store()
        }
    }

    private func store() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let profile {
            model.updateProfile(profile.id, name: trimmed, look: look, ageLimit: ageLimit)
            done(nil)
        } else {
            done(model.addProfile(named: trimmed, look: look, ageLimit: ageLimit))
        }
    }
}
