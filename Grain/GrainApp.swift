import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

@main
struct GrainApp: App {
    @AppStorage("language") private var language = Language.en
    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var updates = UpdateChecker()
    @State private var hour = Calendar.current.component(.hour, from: Date())
    @State private var clockSubscription: AnyCancellable?
    @AppStorage("timeAuto") private var timeAuto = true
    @AppStorage("timeShift") private var timeShift = 0
    @State private var desktop = DesktopWallpaper()
    @AppStorage("automatic") private var automatic = false
    @State private var wallpaper: Wallpaper = Studio.restore("wallpaperJSON", legacy: "currentWallpaper") ?? Wallpaper.presets[0].wallpaper
    @State private var favorites: [Favorite] = Studio.restore("favoritesJSON", legacy: "wallpaperFavorites") ?? []
    @State private var source = UUID()
    @State private var schedule = FavoriteSchedule()
    @AppStorage("rotateFavorites") private var rotation = false
    @AppStorage("selectRotation") private var selecting = false
    @AppStorage("randomOrder") private var randomOrder = false
    @AppStorage("rotateOnLock") private var onLock = true
    @AppStorage("rotationMinutes") private var minutes = 60
    @AppStorage("timePreset") private var timePreset = false
    @AppStorage("animated") private var animated = UserDefaults.standard.bool(forKey: "wallpaperAnimated")
    @AppStorage("fps") private var fps = 24.0
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("", id: "main") {
            MainView(desktop: desktop, automatic: $automatic, wallpaper: $wallpaper, favorites: $favorites,
                     rotation: $rotation, selecting: $selecting, randomOrder: $randomOrder, onLock: $onLock, minutes: $minutes, source: source, hour: hour)
                .frame(minWidth: 900, minHeight: 680)
                .environment(\.locale, Locale(identifier: language.rawValue))
                .id(language)
                .preferredColorScheme(appearance.scheme)
                .onAppear { updates.check(manual: false) }
                .sheet(isPresented: Binding(get: { updates.result != nil }, set: {
                    if !$0 { updates.result = nil }
                })) {
                    UpdatePanel(checker: updates)
                        .tint(wallpaper.interfaceAccent.color)
                        .preferredColorScheme(appearance.scheme)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 750)
        .onChange(of: FavoriteSchedule.Options(enabled: rotation, onLock: onLock, minutes: minutes), initial: true) { _, options in
            schedule.configure(options, action: rotate)
        }
        .onChange(of: timePreset && timeAuto, initial: true) { _, enabled in
            clockSubscription = nil
            hour = Calendar.current.component(.hour, from: Date())
            guard enabled else { return }
            clockSubscription = Timer.publish(every: 10, on: .main, in: .common)
                .autoconnect().sink { now in
                    let current = Calendar.current.component(.hour, from: now)
                    guard current != hour else { return }
                    hour = current
                    guard timePreset && timeAuto, let screen = NSScreen.main else { return }
                    var next = wallpaper
                    next.colors = Wallpaper.timeOfDay(hour: current + timeShift).colors
                    applyScheduled(next, on: screen)
                }
        }
        .onChange(of: wallpaper) { _, value in Studio.save(value, key: "wallpaperJSON") }
        .commands {
            CommandGroup(after: .appInfo) { updateButton }
            CommandMenu(tr("wallpapers")) { hideButton }
        }

        MenuBarExtra("Grain", systemImage: "g.circle.fill") {
            Button(tr("open")) {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            hideButton
            updateButton
            Divider()
            Button(tr("quit")) { NSApp.terminate(nil) }
        }
    }

    private var updateButton: some View {
        Button(tr(updates.checking ? "checking" : "checkUpdates")) {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            updates.check(manual: true)
        }
    }

    private func rotate() {
        let pool = selecting ? favorites.filter { $0.participates == true } : favorites
        guard rotation, let screen = NSScreen.main,
              let next = Favorite.next(in: pool, after: wallpaper, random: randomOrder) else { return }
        timePreset = false
        applyScheduled(next, on: screen)
    }

    private func applyScheduled(_ next: Wallpaper, on screen: NSScreen) {
        wallpaper = next
        desktop.fps = fps
        do {
            if automatic {
                try desktop.startAutomatic(next, animated: animated, on: screen, source: source)
            } else {
                try desktop.play(next, animated: animated, on: screen, at: 0)
            }
        } catch {
            rotation = false
            NSApp.presentError(error)
        }
    }

    private var hideButton: some View {
        Button(tr("hide")) {
            automatic = false
            rotation = false
            if timeAuto { timePreset = false }
            desktop.stop(restoreSystemWallpaper: true)
        }
        .disabled(!desktop.isPlaying && !desktop.isStarting && !rotation && !(timePreset && timeAuto))
    }
}

@MainActor
private final class FavoriteSchedule {
    struct Options: Equatable {
        let enabled: Bool
        let onLock: Bool
        let minutes: Int
    }

    private var subscription: AnyCancellable?

    func configure(_ options: Options, action: @escaping @MainActor () -> Void) {
        subscription = nil
        guard options.enabled else { return }
        if options.onLock {
            subscription = DistributedNotificationCenter.default()
                .publisher(for: Notification.Name("com.apple.screenIsLocked"))
                .receive(on: RunLoop.main)
                .sink { _ in action() }
        } else {
            let interval = TimeInterval(min(1440, max(1, options.minutes)) * 60)
            subscription = Timer.publish(every: interval, on: .main, in: .common)
                .autoconnect().sink { _ in action() }
        }
    }
}

private enum Appearance: String, CaseIterable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

private struct AppearanceMenu: View {
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        Menu {
            Picker(tr("appearance"), selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { item in
                    Label(tr(item.rawValue), systemImage: item.symbol).tag(item)
                }
            }.pickerStyle(.inline)
        } label: {
            Image(systemName: appearance.symbol)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 36, height: 28).fixedSize().foregroundStyle(.tint)
        .accessibilityLabel(tr("appearance")).help(tr("appearance"))
    }
}

private enum Studio {
    static let panel = surface(light: 0.975, dark: 0.11)
    static let canvas = surface(light: 0.91, dark: 0.065)
    static let line = Color.primary.opacity(0.11)

    private static func surface(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let tone = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: tone, green: tone, blue: tone + 0.01, alpha: 1)
        })
    }

    static func restore<T: Decodable>(_ key: String, legacy: String = "") -> T? {
        let defaults = UserDefaults.standard
        for name in [key, legacy] where !name.isEmpty {
            if let data = defaults.data(forKey: name) ?? defaults.string(forKey: name)?.data(using: .utf8),
               let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        }
        return nil
    }

    static func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: key)
        }
    }
}

private struct StudioButton: ButtonStyle {
    var primary = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .foregroundStyle(primary ? AnyShapeStyle(scheme == .dark ? Color.black : Color.white) : AnyShapeStyle(.tint))
            .background(.tint.opacity(primary ? 1 : hovered ? 0.17 : 0.075), in: .rect(cornerRadius: 7))
            .brightness(primary && hovered ? 0.06 : 0)
            .opacity(enabled ? configuration.isPressed ? 0.65 : 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

private extension View {
    func studioField() -> some View {
        textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background(.primary.opacity(0.045), in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Studio.line).allowsHitTesting(false) }
    }
}

private struct MainView: View {
    let desktop: DesktopWallpaper
    @Binding var automatic: Bool
    @AppStorage("animated") private var animated = UserDefaults.standard.bool(forKey: "wallpaperAnimated")
    @AppStorage("speed") private var speed = UserDefaults.standard.object(forKey: "animationSpeed") as? Double ?? 1
    @AppStorage("fps") private var fps = 24.0
    @AppStorage("advancedEditing") private var advanced = false
    @AppStorage("timePreset") private var timePreset = false
    @AppStorage("timeAuto") private var timeAuto = true
    @AppStorage("timeHour") private var timeHour = 12
    @AppStorage("timeShift") private var timeShift = 0
    @AppStorage("editorTab") private var tab = 0
    @AppStorage("showPreview") private var showPreview = true
    @AppStorage("autoHue1") private var hue1 = 0.0
    @AppStorage("autoHue2") private var hue2 = 0.5
    @AppStorage("autoSaturation1") private var sat1 = 0.5
    @AppStorage("autoSaturation2") private var sat2 = 0.5
    @Binding var wallpaper: Wallpaper
    @Binding var favorites: [Favorite]
    @Binding var rotation: Bool
    @Binding var selecting: Bool
    @Binding var randomOrder: Bool
    @Binding var onLock: Bool
    @Binding var minutes: Int
    let source: UUID
    let hour: Int
    @AppStorage("generationMode") private var generation = 2
    @AppStorage("lightness1") private var light1 = 0.54
    @AppStorage("lightness2") private var light2 = 0.50
    @State private var size: PixelSize = {
        if let saved: PixelSize = Studio.restore("wallpaperSizeJSON"),
           (1...8192).contains(saved.width), (1...8192).contains(saved.height) { return saved }
        return PixelSize(width: 3840, height: 2160)
    }()
    @State private var clock = PreviewClock()
    @State private var naming = false
    @State private var name = ""
    @State private var wheel = false
    @State private var importing = false
    @State private var input = ""
    @State private var invalid = false
    @State private var motion = false
    @State private var status = ""
    @State private var exporting = false
    @State private var error: String?

    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        let color = wallpaper.interfaceAccent
        guard scheme == .light else { return color.color }
        var hsl = color.hsl
        while hsl.color.luminance > 0.14 {
            hsl.lightness = max(0, hsl.lightness - 0.025)
        }
        return hsl.color.color
    }
    private var effectiveHour: Int { timeAuto ? (hour + timeShift + 24) % 24 : timeHour }
    private var editable: Binding<Wallpaper> {
        Binding(get: { wallpaper }, set: { timePreset = false; wallpaper = $0 })
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if showPreview {
                        WallpaperPreview(wallpaper: wallpaper, size: size, animated: animated,
                                         speed: speed, fps: fps, clock: clock)
                        Studio.line.frame(width: 1)
                    }
                    VStack(spacing: 0) {
                        segments([tr("editor"), tr("preset"), tr("favorites")], selection: $tab)
                            .padding(.horizontal, 15).padding(.vertical, 16)
                        rule
                        switch tab {
                        case 1: presets
                        case 2: favoritesPanel
                        default: inspector
                        }
                    }
                    .frame(width: showPreview ? 316 : nil)
                    .frame(maxWidth: showPreview ? nil : .infinity, maxHeight: .infinity)
                }
                rule
                footer
            }
            .overlay(alignment: .top) {
                header
                    .offset(y: -geometry.safeAreaInsets.top - 1.5)
            }
        }
        .background(Studio.panel.ignoresSafeArea())
        .tint(accent)
        .buttonStyle(StudioButton())
        .onChange(of: wallpaper) { status = "" }
        .onChange(of: size) { _, value in
            Studio.save(value, key: "wallpaperSizeJSON")
            status = ""
        }
        .onChange(of: animated) { status = "" }
        .onChange(of: effectiveHour, initial: true) { _, _ in syncTime() }
        .onChange(of: automatic, initial: true) { _, active in
            if active { apply() } else { desktop.stopAutomatic(source: source) }
        }
        .onChange(of: speed, initial: true) { _, value in desktop.speed = value }
        .task(id: Playback(wallpaper: wallpaper, animated: animated, fps: fps)) {
            guard automatic else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            desktop.fps = fps
            desktop.updateAutomatic(wallpaper, animated: animated, source: source)
        }
        .onChange(of: desktop.error) { _, message in
            if let message { automatic = false; error = message; status = "" }
        }
        .alert(tr("failure"), isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button(tr("ok")) {} } message: { Text(error ?? "") }
    }

    private var rule: some View { Studio.line.frame(height: 1) }

    private var header: some View {
        HStack(spacing: 9) {
            Text("Grain").font(.system(size: 18, weight: .bold, design: .serif))
            Text(tr("subtitle")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Spacer(minLength: 24).contentShape(Rectangle()).gesture(WindowDragGesture())
            headerActions.buttonStyle(.plain)
        }
        .padding(.leading, 78)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 37.5)
        .background(Studio.panel)
        .overlay(alignment: .bottom) { rule }
    }

    private var headerActions: some View {
        HStack(spacing: 9) {
            Button { showPreview.toggle() } label: {
                Image(systemName: showPreview ? "rectangle.split.2x1" : "rectangle")
                    .frame(width: 36, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityLabel(tr(showPreview ? "hidePreview" : "showPreview"))
            .help(tr(showPreview ? "hidePreview" : "showPreview"))
            AppearanceMenu()
            LanguageMenu()
            Button {
                name = wallpaper.suggestedName
                naming = true
            } label: {
                Image(systemName: favorites.contains { $0.wallpaper == wallpaper } ? "heart.fill" : "heart")
                    .frame(width: 36, height: 28)
            }
            .help(tr("favorite"))
            .accessibilityLabel(tr("favorite"))
            .alert(tr("favorite"), isPresented: $naming) {
                TextField(tr("name"), text: $name)
                Button(tr("cancel"), role: .cancel) {}
                Button(tr("add")) {
                    favorites.insert(Favorite(name: name.trimmingCharacters(in: .whitespacesAndNewlines), wallpaper: wallpaper), at: 0)
                    Studio.save(favorites, key: "favoritesJSON")
                    status = tr("savedFavorite")
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Studio.line.frame(width: 1, height: 20).padding(.horizontal, 3)
            segments([tr("parameters"), tr("color"), tr("both")], selection: $generation)
            Button {
                switch generation {
                case 0: editable.wrappedValue.randomizeParameters()
                case 1: editable.wrappedValue.randomizeColors()
                default: choose(.random())
                }
            } label: {
                Image(systemName: "dice").font(.system(size: 14))
                    .frame(width: 36, height: 28)
                    .foregroundStyle(.white)
                    .background(accent, in: .rect(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("generate"))
            .help(tr("generate"))
        }
    }

    private func segments(_ titles: [String], selection: Binding<Int>) -> some View {
        HStack(spacing: 2) {
            ForEach(titles.indices, id: \.self) { i in
                let selected = selection.wrappedValue == i
                Button { selection.wrappedValue = i } label: {
                    Text(titles[i]).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        .padding(.horizontal, 11).frame(height: 25)
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .background(.tint.opacity(selected ? 0.15 : 0), in: .rect(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(3).background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
    }

    private func choose(_ value: Wallpaper) {
        editable.wrappedValue = value
    }

    private func syncTime() {
        guard timePreset else { return }
        let colors = Wallpaper.timeOfDay(hour: effectiveHour).colors
        if wallpaper.colors != colors { wallpaper.colors = colors }
    }

    private var systemPreset: Wallpaper {
        Wallpaper.accent(PaletteColor(color: Color(nsColor: .controlAccentColor)) ?? wallpaper.interfaceAccent)
    }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 125, maximum: 260), spacing: 10)] }

    private var presets: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                Section {
                    WallpaperCard(name: "Time", wallpaper: .timeOfDay(hour: effectiveHour), selected: timePreset) {
                        rotation = false
                        timePreset = true
                        syncTime()
                    }
                    WallpaperCard(name: tr("accent"), wallpaper: systemPreset, selected: !timePreset && systemPreset == wallpaper) {
                        choose(systemPreset)
                    }
                } header: {
                    sectionTitle(tr("groupDynamic"))
                } footer: {
                    if timePreset { timeControls }
                }
                ForEach(Wallpaper.presetGroups, id: \.title) { group in
                    Section {
                        ForEach(group.items, id: \.name) { item in
                            let parts = item.name.components(separatedBy: " · ")
                            WallpaperCard(name: parts.last ?? item.name, wallpaper: item.wallpaper,
                                          subtitle: parts.count > 1 ? parts.first : nil,
                                          selected: !timePreset && item.wallpaper == wallpaper) {
                                choose(item.wallpaper)
                            }
                        }
                    } header: {
                        VStack(spacing: 14) {
                            rule
                            sectionTitle(tr(group.title))
                        }
                    }
                }
            }.padding(16)
        }
    }

    private var duration: String {
        if minutes < 60 { return tr("minutesValue", minutes) }
        return minutes % 60 == 0 ? tr("hoursValue", minutes / 60) : tr("duration", minutes / 60, minutes % 60)
    }

    private var favoritesPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Toggle(tr("rotation"), isOn: $rotation)
                    .toggleStyle(.switch).controlSize(.small).font(.headline)
                    .disabled(favorites.isEmpty)
                    .onChange(of: rotation) { _, enabled in if enabled { timePreset = false } }
                if rotation {
                    Picker(tr("order"), selection: $randomOrder) {
                        Text(tr("sequential")).tag(false)
                        Text(tr("random")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    Text(tr("frequency")).font(.subheadline)
                    Picker(tr("frequency"), selection: $onLock) {
                        Text(tr("lock")).tag(true)
                        Text(tr("timer")).tag(false)
                    }.labelsHidden().frame(maxWidth: .infinity)
                    if !onLock {
                        HStack {
                            Text(tr("interval"))
                            Spacer()
                            Text(duration).monospacedDigit().foregroundStyle(.tint)
                        }
                        HStack {
                            Slider(value: integer($minutes), in: 1...1440) { Text(tr("intervalMinutes")) }
                                .labelsHidden().accessibilityValue(duration)
                            Stepper(tr("minutes"), value: $minutes, in: 1...1440).labelsHidden()
                        }
                    }
                    Text(tr("rotationHint"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !favorites.isEmpty {
                    Toggle(tr("select"), isOn: $selecting).toggleStyle(.checkbox)
                    if selecting && !favorites.contains(where: { $0.participates == true }) {
                        Text(tr("paused")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                rule
                if favorites.isEmpty {
                    ContentUnavailableView(tr("empty"), systemImage: "heart",
                        description: Text(tr("emptyHint")))
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(favorites) { item in
                            let included = item.participates == true
                            WallpaperCard(name: item.name, wallpaper: item.wallpaper,
                                          selected: selecting ? included : !timePreset && wallpaper == item.wallpaper) {
                                if selecting {
                                    if let i = favorites.firstIndex(where: { $0.id == item.id }) {
                                        favorites[i].participates = !included
                                        Studio.save(favorites, key: "favoritesJSON")
                                    }
                                } else {
                                    choose(item.wallpaper)
                                }
                            }
                            .opacity(selecting && !included ? 0.5 : 1)
                            .overlay(alignment: .topTrailing) {
                                if selecting && included {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.white, .black.opacity(0.75))
                                        .padding(6).allowsHitTesting(false)
                                }
                            }
                            .contextMenu {
                                Button(tr("removeFavorite"), role: .destructive) {
                                    favorites.removeAll { $0.id == item.id }
                                    if favorites.isEmpty { rotation = false }
                                    Studio.save(favorites, key: "favoritesJSON")
                                }
                            }
                        }
                    }
                }
            }.padding(16)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
    }


    private var inspector: some View {
        ScrollView {
            if showPreview {
                VStack(alignment: .leading, spacing: 20) {
                    palette
                    rule
                    Toggle(tr("advanced"), isOn: $advanced)
                        .toggleStyle(.switch).controlSize(.small).font(.subheadline)
                    textureSettings
                    rule
                    compositionSettings
                }
                .padding(20)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340, maximum: 900), spacing: 14)],
                          alignment: .leading, spacing: 14) {
                    inspectorCard {
                        palette
                    }
                    inspectorCard {
                        Toggle(tr("advanced"), isOn: $advanced)
                            .toggleStyle(.switch).controlSize(.small).font(.subheadline)
                        textureSettings
                    }
                    inspectorCard {
                        compositionSettings
                    }
                }
                .padding(16)
            }
        }
    }

    private var textureSettings: some View {
        VStack(spacing: 11) {
            sectionTitle(tr("texture"))
            sliderRow(tr("chaos"), editable.chaos, 0...1)
            sliderRow(tr("grain"), editable.grain, 0...1)
            if advanced {
                sliderRow(tr("grainSize"), editable.grainSize, Wallpaper.grainSizeRange, step: 0.05, units: " px", mult: 1)
                sliderRow(tr("density"), editable.grainDensity, 0...1, step: 0.001)
                sliderRow(tr("variance"), editable.grainVariance, 0...1)
                rule
                sectionTitle(tr("levels"))
                sliderRow(tr("shadows"), editable.grainLevelBlack, 0...0.85)
                sliderRow(tr("gamma"), editable.grainLevelGamma, 0.2...3, step: 0.05, units: "×", mult: 1)
                sliderRow(tr("highlights"), editable.grainLevelWhite, 0.1...1)
            }
        }
    }

    private var compositionSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(tr("layout"))
            HStack {
                NumericField(title: tr("seed"), value: editable.seed, range: 1...99_998)
                    .frame(width: 76)
                Button { editable.wrappedValue.shuffle() } label: {
                    Label(tr("shuffle"), systemImage: "shuffle").frame(maxWidth: .infinity)
                }
            }
            if advanced {
                Slider(value: integer(editable.seed), in: 1...99_998) { Text(tr("layout")) }.labelsHidden()
            }
        }
    }

    private func inspectorCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.primary.opacity(0.035), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Studio.line) }
    }

    private func integer(_ binding: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(binding.wrappedValue) }, set: { binding.wrappedValue = Int($0.rounded()) })
    }

    private var timeControls: some View {
        VStack(spacing: 10) {
            HStack {
                Toggle(tr("systemTime"), isOn: $timeAuto)
                Spacer()
                Button(tr("off")) { timePreset = false }.help(tr("disableTime"))
            }
            if timeAuto {
                sliderRow(tr("offset"), integer($timeShift), -12...12, step: 1, units: tr("hoursUnit"), mult: 1)
            } else {
                sliderRow(tr("hour"), integer($timeHour), 0...23, step: 1, units: "", mult: 1)
            }
            Text("\(Wallpaper.timePhaseName(forHour: effectiveHour)) · \(effectiveHour):00").foregroundStyle(.secondary)
        }.font(.system(size: 12))
    }

    private var palette: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                sectionTitle(tr("palette"))
                tool("circle.hexagongrid", tr("wheel")) { wheel.toggle() }
                    .popover(isPresented: $wheel) {
                        VStack(spacing: 16) {
                            Text(tr("wheel")).font(.headline)
                            AutoPaletteWheel(hue1: $hue1, saturation1: $sat1, hue2: $hue2, saturation2: $sat2,
                                             light1: $light1, light2: $light2, onChange: generatePalette)
                            Button(tr("create"), action: generatePalette)
                        }.padding(20).tint(accent)
                    }
                tool("square.and.arrow.down", tr("importPalette")) { importing = true; invalid = false }
                    .popover(isPresented: $importing) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(tr("importHint")).font(.headline)
                            TextField("#ED625D, #42B6C6", text: $input).studioField().onSubmit(importColors)
                            if invalid { Text(tr("invalid")).foregroundStyle(.red) }
                            Button(tr("import"), action: importColors)
                        }.padding(16).frame(width: 300).tint(accent)
                    }
                tool("plus", tr("addColor")) {
                    editable.colors.wrappedValue.append(PaletteColor(UInt32.random(in: 0...0xFFFFFF)))
                }.disabled(wallpaper.colors.count >= Wallpaper.colorRange.upperBound)
            }
            if showPreview {
                paletteRows
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 360), spacing: 10)], spacing: 10) {
                    paletteRows
                }
            }
        }
    }

    private var paletteRows: some View {
        ForEach(Array(wallpaper.colors.enumerated()), id: \.element.id) { index, color in
            PaletteRow(color: Binding(get: {
                wallpaper.colors.first { $0.id == color.id } ?? color
            }, set: { value in
                if let i = wallpaper.colors.firstIndex(where: { $0.id == color.id }) {
                    editable.wrappedValue.colors[i].update(from: value)
                }
            }), usage: Binding(get: {
                wallpaper.colors.first { $0.id == color.id }?.usage ?? color.usage
            }, set: { value in
                if let i = wallpaper.colors.firstIndex(where: { $0.id == color.id }) {
                    editable.wrappedValue.colors[i].updateUsage(to: value)
                }
            }), index: index, canRemove: wallpaper.colors.count > 2, showsUsage: advanced) {
                editable.wrappedValue.colors.removeAll { $0.id == color.id }
            }
            .contextMenu {
                Button(tr("up")) { editable.wrappedValue.colors.swapAt(index, index - 1) }.disabled(index == 0)
                Button(tr("down")) { editable.wrappedValue.colors.swapAt(index, index + 1) }
                    .disabled(index == wallpaper.colors.count - 1)
            }
        }
    }

    private func tool(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 20, height: 20).contentShape(Rectangle())
        }.buttonStyle(.borderless).foregroundStyle(.tint).accessibilityLabel(title).help(title)
    }

    private func importColors() {
        var next = wallpaper
        guard next.importPalette(input) else { invalid = true; return }
        choose(next)
        input = ""
        importing = false
    }

    private func generatePalette() {
        editable.wrappedValue.colors = Wallpaper.autoPalette(hue1: hue1, saturation1: sat1, hue2: hue2, saturation2: sat2,
                                                                     lightness1: light1, lightness2: light2)
    }

    private var footer: some View {
        HStack(spacing: 9) {
            Button(action: save) {
                Label(exporting ? tr("saving") : tr("save"), systemImage: "arrow.down.to.line")
            }.buttonStyle(StudioButton(primary: true)).disabled(exporting)
                .keyboardShortcut("s")
            SizeMenu(size: $size)
            NumericField(title: tr("width"), value: $size.width, range: 1...8192).frame(width: 58)
            Text("×").foregroundStyle(.secondary)
            NumericField(title: tr("height"), value: $size.height, range: 1...8192).frame(width: 58)
            Text("px").foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
            Button { motion = true } label: {
                ViewThatFits(in: .horizontal) {
                    Label(animated ? tr("dynamic") : tr("static"), systemImage: animated ? "waveform" : "photo").fixedSize()
                    Image(systemName: animated ? "waveform" : "photo")
                }
            }.accessibilityLabel(animated ? tr("dynamic") : tr("static")).popover(isPresented: $motion) {
                VStack(spacing: 14) {
                    Toggle(tr("motion"), isOn: $animated).toggleStyle(.switch)
                    sliderRow(tr("speed"), $speed, 0.2...3, step: 0.1, units: "×", mult: 1)
                    sliderRow(tr("fps"), $fps, 1...120, step: 1, units: " FPS", mult: 1)
                }.padding(18).frame(width: 275).tint(accent)
            }
            Toggle(tr("auto"), isOn: $automatic).toggleStyle(.switch).controlSize(.small).fixedSize()
                .help(tr("autoHint"))
            Button(action: apply) {
                Label(tr("apply"), systemImage: "desktopcomputer")
            }.fixedSize().disabled(automatic || desktop.isStarting)
        }
        .padding(.horizontal, 22).frame(height: 60)
    }

    private func apply() {
        guard let screen = NSScreen.main else { error = tr("noScreen"); automatic = false; return }
        do {
            desktop.speed = speed
            desktop.fps = fps
            if automatic {
                try desktop.startAutomatic(wallpaper, animated: animated, on: screen, source: source)
            } else {
                try desktop.play(wallpaper, animated: animated, on: screen, at: animated ? clock.phase : 0)
            }
            status = automatic ? "" : tr("applied")
        } catch {
            automatic = false
            self.error = error.localizedDescription
        }
    }

    private func save() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "grain-wallpaper.png"
        let snapshot = wallpaper
        let dimensions = size
        let time: Float = animated ? clock.phase : 0
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            exporting = true
            Task {
                defer { exporting = false }
                do {
                    try await WallpaperRenderer.shared.value.writePNG(snapshot, size: dimensions, to: url, time: time)
                    status = tr("saved")
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}

private struct SizeMenu: View {
    @Binding var size: PixelSize

    private struct Group {
        let name: String
        let icon: String
        let options: [(name: String, width: Int, height: Int)]
    }

    private var groups: [Group] { [
        Group(name: tr("landscape"), icon: "display", options: [
            ("720p", 1280, 720), ("1080p", 1920, 1080), ("QHD", 2560, 1440),
            ("4K", 3840, 2160), ("8K", 7680, 4320)
        ]),
        Group(name: tr("portrait"), icon: "iphone", options: [
            (tr("phone"), 1206, 2622), ("iPhone 18 Pro", 1206, 2622),
            ("iPhone 18 Pro Max", 1320, 2868), ("Full HD", 1080, 1920)
        ]),
        Group(name: tr("wide"), icon: "rectangle.ratio.16.to.9", options: [
            ("16:10", 1920, 1200), ("16:10 QHD+", 2560, 1600), ("16:10 Retina", 2880, 1800),
            ("16:10 UHD+", 3840, 2400), ("UltraWide", 2560, 1080), ("UWQHD", 3440, 1440),
            ("UWQHD+", 3840, 1600), ("5K2K", 5120, 2160), ("32:9", 3840, 1080), ("Dual QHD", 5120, 1440)
        ]),
        Group(name: tr("other"), icon: "square.on.square", options: [
            ("1:1", 2048, 2048), ("4:3", 2048, 1536), ("3:2", 3000, 2000),
            ("iPad", 1640, 2360), ("iPad Pro 11″", 1668, 2420), ("iPad Air 11″", 1640, 2360),
            ("iPad Pro 13″", 2064, 2752), ("iPad Air 13″", 2048, 2732)
        ])
    ] }

    var body: some View {
        Menu {
            ForEach(groups, id: \.name) { group in
                Menu {
                    ForEach(group.options, id: \.name) { option in
                        let dimensions = PixelSize(width: option.width, height: option.height)
                        Button { size = dimensions } label: {
                            Label("\(option.name)   \(String(option.width)) × \(String(option.height))",
                                  systemImage: dimensions == size ? "checkmark" : group.icon)
                        }
                    }
                } label: { Label(group.name, systemImage: group.icon) }
            }
            Divider()
            Button { size = PixelSize(width: size.height, height: size.width) } label: {
                Label(tr("swap"), systemImage: "arrow.left.arrow.right")
            }
        } label: {
            Label(tr("size"), systemImage: "rectangle.split.2x1")
        }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.tint)
    }
}

private struct Playback: Equatable {
    let wallpaper: Wallpaper
    let animated: Bool
    let fps: Double
}

private struct SurfaceView: NSViewRepresentable {
    let frame: WallpaperFrame

    func makeNSView(context: Context) -> WallpaperSurface { WallpaperSurface(frame: .zero) }
    func updateNSView(_ view: WallpaperSurface, context: Context) { view.display(frame) }
}

@MainActor
private final class PreviewClock {
    var phase: Float = 0
}

private struct WallpaperPreview: View {
    let wallpaper: Wallpaper
    let size: PixelSize
    let animated: Bool
    let speed: Double
    let fps: Double
    let clock: PreviewClock
    @Environment(\.displayScale) private var scale
    @State private var frame: WallpaperFrame?
    @State private var failure: String?

    private struct Request: Equatable {
        let playback: Playback
        let dimensions: PixelSize
        let aspect: Double
        let speed: Double
    }

    var body: some View {
        GeometryReader { proxy in
            let edge = Int(max(proxy.size.width, proxy.size.height) * scale)
            let dimensions = size.preview(maxEdge: min(4096, max(1, edge)))
            ZStack {
                if let failure {
                    Text(failure).foregroundStyle(.secondary)
                } else if let frame {
                    SurfaceView(frame: frame)
                } else {
                    ProgressView()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(.rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Studio.line) }
            .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
            .task(id: Request(playback: Playback(wallpaper: wallpaper, animated: animated, fps: fps),
                              dimensions: dimensions, aspect: size.aspect, speed: speed)) {
                do {
                    failure = nil
                    let renderer = try await WallpaperRenderer.shared.value
                    var previous = ContinuousClock.now
                    repeat {
                        let now = ContinuousClock.now
                        let elapsed = previous.duration(to: now).components
                        previous = now
                        let delta = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                        let time: Float = animated ? clock.phase + Float(min(delta, 0.1) * 0.45 * speed) : 0
                        let image = try await renderer.render(wallpaper, size: dimensions, aspect: size.aspect,
                                                              time: time, meshMaxEdge: 1600)
                        try Task.checkCancellation()
                        clock.phase = time
                        frame = WallpaperFrame(image: image, wallpaper: wallpaper, aspect: size.aspect)
                        if !animated { break }
                        try await Task.sleep(until: now + .seconds(1 / max(1, fps)))
                    } while !Task.isCancelled
                } catch {
                    if !Task.isCancelled { failure = error.localizedDescription }
                }
            }
        }
        .aspectRatio(size.aspect, contentMode: .fit)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Studio.canvas)
    }
}

private func sliderRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                       step: Double = 0.01, units: String = "%", mult: Double = 100) -> some View {
    let number = (value.wrappedValue * mult).formatted(.number.precision(.fractionLength(0...2)))
    return VStack(spacing: 2) {
        HStack {
            Text(title)
            Spacer()
            Text(number + units).monospacedDigit().foregroundStyle(.secondary)
        }.font(.system(size: 12, weight: .medium))
        Slider(value: value, in: range, step: step) { Text(title) }.labelsHidden()
    }
}

private struct AutoPaletteWheel: View {
    @Binding var hue1: Double
    @Binding var saturation1: Double
    @Binding var hue2: Double
    @Binding var saturation2: Double
    @Binding var light1: Double
    @Binding var light2: Double
    let onChange: () -> Void

    @State private var activePoint: Int?

    @State private var selected = 1
    @State private var markers: [PaletteColor] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let diameter: Double = 214

    private var colors: [PaletteColor] {
        Wallpaper.autoPalette(hue1: hue1, saturation1: saturation1, hue2: hue2, saturation2: saturation2,
                              lightness1: light1, lightness2: light2)
    }

    private var lightness: Double { selected == 1 ? light1 : light2 }

    var body: some View {
        VStack(spacing: 12) {
            wheel
            HStack(spacing: 8) {
                ForEach(1...2, id: \.self) { i in
                    Button { selected = i } label: {
                        HStack {
                            Circle().fill(colors[i * 2 - 1].color).frame(width: 14, height: 14)
                                .overlay { Circle().strokeBorder(.white.opacity(0.35)) }
                            Text(tr("point", i))
                        }.frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(.tint.opacity(selected == i ? 0.18 : 0), in: .rect(cornerRadius: 6))
                    }.buttonStyle(.plain)
                }
            }
            sliderRow(tr("saturation"), selected == 1 ? $saturation1 : $saturation2, 0...1)
            sliderRow(tr("brightness"), selected == 1 ? $light1 : $light2, 0...1)
        }
        .frame(width: 238)
        .onAppear { markers = colors }
        .onChange(of: [hue1, hue2, saturation1, saturation2, light1, light2]) {
            onChange()
            if activePoint == nil { settle() }
        }
    }

    private func settle() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.75)) { markers = colors }
    }

    private var wheel: some View {
        ZStack {
            Circle()
                .fill(AngularGradient(colors: wheelColors, center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)))
            Circle()
                .fill(RadialGradient(colors: [Color(white: lightness), Color(white: lightness).opacity(0)],
                                     center: .center, startRadius: 0, endRadius: diameter / 2))
            Circle()
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            point(hue: hue1, saturation: saturation1, index: 1)
            point(hue: hue2, saturation: saturation2, index: 2)
            ForEach(markers.indices, id: \.self) { index in
                if index.isMultiple(of: 2) { palettePoint(color: markers[index], index: index) }
            }
        }
        .frame(width: diameter, height: diameter)
        .coordinateSpace(name: "autoPaletteWheel")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("wheelHint"))
    }

    private var wheelColors: [Color] {
        (0...12).map {
            HSL(hue: Double($0) / 12, saturation: 1, lightness: lightness).color.color
        }
    }

    private func point(hue: Double, saturation: Double, index: Int) -> some View {
        let position = position(hue: hue, saturation: saturation)
        return Circle()
            .fill(HSL(hue: hue, saturation: saturation, lightness: index == 1 ? light1 : light2).color.color)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            .frame(width: 18, height: 18)
            .position(x: position.x, y: position.y)
            .zIndex(selected == index ? 2 : 1)
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: CoordinateSpace.named("autoPaletteWheel"))
                .onChanged { value in
                    selected = index
                    activePoint = index
                    move(index: index, to: value.location)
                }.onEnded { _ in
                    activePoint = nil
                    settle()
                })
            .accessibilityLabel(tr("anchor", index))
            .accessibilityValue(tr("hs", Int((hue * 360).rounded()), Int((saturation * 100).rounded())))
    }

    private func position(hue: Double, saturation: Double) -> CGPoint {
        let angle = hue * 2 * .pi
        let radius = min(1, max(0, saturation)) * (diameter / 2 - 9)
        return CGPoint(x: diameter / 2 + sin(angle) * radius,
                       y: diameter / 2 - cos(angle) * radius)
    }

    private func move(index: Int, to location: CGPoint) {
        let dx = Double(location.x) - diameter / 2
        let dy = Double(location.y) - diameter / 2
        let saturation = min(1, hypot(dx, dy) / (diameter / 2 - 9))
        var hue = atan2(dx, -dy) / (2 * .pi)
        if hue < 0 { hue += 1 }
        if index == 1 {
            hue1 = hue
            saturation1 = saturation
        } else {
            hue2 = hue
            saturation2 = saturation
        }
    }

    private func palettePoint(color: PaletteColor, index: Int) -> some View {
        let hsl = color.hsl
        var position = position(hue: hsl.hue, saturation: hsl.saturation)
        if hsl.saturation < 0.18 {
            let angle = Double(index) * .pi / 3
            let separation = 18 * (1 - hsl.saturation / 0.18)
            position.x += cos(angle) * separation
            position.y += sin(angle) * separation
        }
        return Circle()
            .fill(color.color)
            .frame(width: 12, height: 12)
            .overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1) }
            .shadow(radius: 2)
            .position(x: position.x, y: position.y)
            .allowsHitTesting(false)
            .accessibilityLabel(tr("swatch", index))
    }
}


private struct PaletteRow: View {
    @Binding var color: PaletteColor
    @Binding var usage: Int
    let index: Int
    let canRemove: Bool
    let showsUsage: Bool
    let remove: () -> Void

    @State private var hex = ""
    @State private var showingHSL = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 10) {
                Button {
                    showingHSL.toggle()
                } label: {
                    Capsule()
                        .fill(color.color)
                        .strokeBorder(.white.opacity(0.20))
                        .frame(width: 42, height: 18)
                        .padding(3).background(.primary.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("colorNumber", index + 1))
                .help(tr("editColor"))
                .popover(isPresented: $showingHSL, arrowEdge: .leading) {
                    HSLColorEditor(color: $color).buttonStyle(.automatic)
                }

                TextField("HEX", text: $hex)
                    .studioField()
                    .focused($focused)
                    .accessibilityLabel(tr("hex", index + 1))
                    .onSubmit(commit)
                    .onChange(of: focused) { _, active in if !active { commit() } }

                Button(action: remove) {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.borderless)
                .disabled(!canRemove)
                .help(tr("removeColor"))
                .accessibilityLabel(tr("removeNumber", index + 1))
            }

            if showsUsage {
                HStack {
                    Text(tr("colorUsage"))
                    Spacer()
                    Text("\(usage)%").monospacedDigit().foregroundStyle(.secondary)
                }.font(.system(size: 11, weight: .medium))
                Slider(value: Binding(get: { Double(usage) }, set: { usage = Int($0.rounded()) }),
                       in: 0...100, step: 1) { Text(tr("colorUsage")) }
                    .labelsHidden()
                    .controlSize(.small)
            }
        }
        .onChange(of: color, initial: true) { _, value in hex = value.hex }
    }

    private func commit() {
        if let chosen = PaletteColor(hex: hex), chosen != color { color = chosen }
        hex = color.hex
    }
}

private struct NumericField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text)
            .studioField()
            .multilineTextAlignment(.center)
            .accessibilityLabel(title)
            .focused($focused)
            .onChange(of: value, initial: true) { _, number in text = String(number) }
            .onChange(of: focused) { _, active in if !active { commit() } }
            .onSubmit(commit)
    }

    private func commit() {
        if let number = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            let clamped = min(range.upperBound, max(range.lowerBound, number))
            if value != clamped { value = clamped }
        }
        text = String(value)
    }
}
