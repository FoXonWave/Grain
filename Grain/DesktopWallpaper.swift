import AppKit
import Observation

@MainActor
@Observable
final class DesktopWallpaper {
    var speed = 1.0
    private(set) var error: String?
    private(set) var isStarting = false
    private(set) var automaticSource: UUID?
    var fps = 24.0

    private struct Request: Equatable {
        let wallpaper: Wallpaper
        let displayID: NSNumber
        let animated: Bool
        let fps: Double
    }

    private var request: Request?
    private var window: DesktopWindow?
    private var displayedScreen: NSNumber?
    @ObservationIgnored private var playback: Task<Void, Never>?
    @ObservationIgnored private var phase: Float = 0
    @ObservationIgnored private var rendering = false

    // Статичный снимок играющих обоев в системной картинке: без него закрытие
    // Grain возвращает прежний фон. Обновляется не реже раза в минуту, а после
    // смены обоев — раньше, но не чаще, чем раз в 15 секунд.
    private static let staticSnapshotInterval = 60.0
    private static let changedSnapshotInterval = 15.0

    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var lastSnapshotAt: ContinuousClock.Instant?
    @ObservationIgnored private var lastSnapshotRequest: Request?
    @ObservationIgnored private var snapshotFiles: [NSNumber: URL] = [:]
    @ObservationIgnored private var capturedDisplays: Set<NSNumber> = []
    @ObservationIgnored private var originalWallpapers: [NSNumber: URL] = [:]

    var isPlaying: Bool { window != nil }
    var isAnimated: Bool { request?.animated == true }

    func play(_ wallpaper: Wallpaper, animated: Bool, on screen: NSScreen, at time: Float) throws {
        let id = try Self.requireIdentifier(for: screen)
        automaticSource = nil
        phase = time
        submit(Request(wallpaper: wallpaper, displayID: id, animated: animated, fps: fps))
    }

    func startAutomatic(_ wallpaper: Wallpaper, animated: Bool, on screen: NSScreen, source: UUID) throws {
        let id = try Self.requireIdentifier(for: screen)
        if !animated || request?.displayID != id { phase = 0 }
        automaticSource = source
        submit(Request(wallpaper: wallpaper, displayID: id, animated: animated, fps: fps))
    }

    func stopAutomatic(source: UUID) {
        if automaticSource == source { automaticSource = nil }
    }

    func updateAutomatic(_ wallpaper: Wallpaper, animated: Bool, source: UUID) {
        guard automaticSource == source, let request else { return }
        if !animated { phase = 0 }
        submit(Request(wallpaper: wallpaper, displayID: request.displayID, animated: animated, fps: fps))
    }

    func stop(on screen: NSScreen? = nil, restoreSystemWallpaper: Bool = false) {
        if let screen, Self.identifier(for: screen) != displayedScreen,
           Self.identifier(for: screen) != request?.displayID { return }
        let displayID = screen.flatMap { Self.identifier(for: $0) } ?? displayedScreen ?? request?.displayID
        snapshotTask?.cancel()
        snapshotTask = nil
        playback?.cancel()
        playback = nil
        rendering = false
        request = nil
        automaticSource = nil
        isStarting = false
        window?.orderOut(nil)
        window?.close()
        window = nil
        displayedScreen = nil
        if let displayID {
            finishStaticSnapshot(for: displayID, restore: restoreSystemWallpaper)
        }
    }

    /// Завершает статичные снимки экрана. «Скрыть обои Grain» возвращает прежнюю
    /// системную картинку; при ручном статичном «Применить» системная картинка
    /// уже указывает на другой файл, и снимок просто убирается с диска.
    private func finishStaticSnapshot(for displayID: NSNumber, restore: Bool) {
        let screen = Self.screen(with: displayID)
        if restore, let original = originalWallpapers[displayID], let screen {
            try? NSWorkspace.shared.setDesktopImageURL(original, for: screen, options: [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                .allowClipping: true
            ])
        }
        if let file = snapshotFiles[displayID], let screen,
           NSWorkspace.shared.desktopImageURL(for: screen) != file {
            snapshotFiles.removeValue(forKey: displayID)
            try? FileManager.default.removeItem(at: file)
        }
        capturedDisplays.remove(displayID)
        originalWallpapers.removeValue(forKey: displayID)
        if lastSnapshotRequest?.displayID == displayID {
            lastSnapshotRequest = nil
            lastSnapshotAt = nil
        }
    }

    /// Пока окно Grain играет поверх рабочего стола, записывает статичный снимок
    /// кадра в системную картинку (её же показывает экран блокировки), чтобы
    /// после закрытия приложения остался текущий кадр, а не прежний фон.
    private func scheduleStaticSnapshot(for request: Request, on screen: NSScreen, size: PixelSize) {
        guard snapshotTask == nil else { return }
        let now = ContinuousClock.now
        let changed = lastSnapshotRequest?.wallpaper != request.wallpaper
            || lastSnapshotRequest?.animated != request.animated
        let elapsed = lastSnapshotAt.map { start in
            let parts = start.duration(to: now).components
            return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        } ?? 0
        let due = lastSnapshotAt == nil
            || (lastSnapshotRequest?.displayID != request.displayID)
            || (changed && elapsed >= Self.changedSnapshotInterval)
            || (elapsed >= Self.staticSnapshotInterval && (request.animated || changed))
        guard due else { return }

        if !capturedDisplays.contains(request.displayID) {
            capturedDisplays.insert(request.displayID)
            if let url = NSWorkspace.shared.desktopImageURL(for: screen) {
                originalWallpapers[request.displayID] = url
            }
        }
        lastSnapshotAt = now
        lastSnapshotRequest = request
        let phase = self.phase
        snapshotTask = Task { [weak self] in
            guard let self else { return }
            defer { self.snapshotTask = nil }
            var file: URL?
            do {
                let renderer = try await WallpaperRenderer.shared.value
                let folder = try FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true
                ).appendingPathComponent("Grain/Wallpapers", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let snapshot = folder.appendingPathComponent(
                    "snapshot-\(request.displayID.stringValue)-\(UUID().uuidString).png")
                file = snapshot
                try await renderer.writePNG(request.wallpaper, size: size, to: snapshot, time: phase)
                guard !Task.isCancelled, self.request == request, self.isPlaying else {
                    try? FileManager.default.removeItem(at: snapshot)
                    return
                }
                try NSWorkspace.shared.setDesktopImageURL(snapshot, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                    .allowClipping: true
                ])
                let previous = self.snapshotFiles[request.displayID]
                self.snapshotFiles[request.displayID] = snapshot
                if let previous, previous != snapshot {
                    try? FileManager.default.removeItem(at: previous)
                }
            } catch {
                // Сбой статичного снимка не должен останавливать динамические обои.
                if let file { try? FileManager.default.removeItem(at: file) }
            }
        }
    }

    private func submit(_ next: Request) {
        guard next != request else { return }
        request = next
        error = nil
        isStarting = displayedScreen != next.displayID
        guard !rendering else { return }
        playback?.cancel()
        playback = Task { [weak self] in
            do {
                let renderer = try await WallpaperRenderer.shared.value
                var previous = ContinuousClock.now
                var previousSize: PixelSize?
                var previousRequest: Request?

                while !Task.isCancelled {
                    guard let self, let current = self.request else { return }
                    guard let screen = Self.screen(with: current.displayID) else {
                        throw PlaybackError.screenUnavailable
                    }

                    let now = ContinuousClock.now
                    let size = Self.pixelSize(of: screen)
                    if current.animated || previousRequest != current || previousSize != size {
                        if current.animated {
                            let elapsed = previous.duration(to: now).components
                            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                            self.phase += Float(min(seconds, 0.1) * 0.45 * self.speed)
                            previous = now
                        }
                        self.rendering = true
                        let image = try await renderer.render(current.wallpaper, size: size,
                                                              aspect: size.aspect, time: self.phase, meshMaxEdge: 1600)
                        try Task.checkCancellation()
                        self.rendering = false
                        if self.request?.displayID == current.displayID {
                            self.present(WallpaperFrame(image: image, wallpaper: current.wallpaper, aspect: size.aspect),
                                         on: screen, displayID: current.displayID)
                        }
                        previousRequest = current
                        previousSize = size
                        if self.request != current { continue }
                        self.scheduleStaticSnapshot(for: current, on: screen, size: size)
                    } else if let window = self.window, window.frame != screen.frame {
                        window.setFrame(screen.frame, display: true)
                    }

                    let interval = current.animated ? max(1.0 / current.fps, 0.001) : 1.0
                    try await Task.sleep(until: now + .seconds(interval))
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.rendering = false
                if self.displayedScreen == self.request?.displayID {
                    self.stop()
                } else {
                    self.request = nil
                    self.automaticSource = nil
                    self.isStarting = false
                }
                self.error = error.localizedDescription
            }
        }
    }

    private func present(_ frame: WallpaperFrame, on screen: NSScreen, displayID: NSNumber) {
        if displayedScreen == displayID, let window, let surface = window.contentView as? WallpaperSurface {
            if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
            surface.display(frame)
        } else {
            let desktop = DesktopWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered,
                                        defer: false)
            let surface = WallpaperSurface(frame: CGRect(origin: .zero, size: screen.frame.size))
            surface.display(frame)
            desktop.contentView = surface
            desktop.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
            desktop.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            desktop.ignoresMouseEvents = true
            desktop.hasShadow = false
            desktop.isExcludedFromWindowsMenu = true
            desktop.isReleasedWhenClosed = false
            desktop.animationBehavior = .none

            desktop.orderFrontRegardless()
            window?.orderOut(nil)
            window?.close()
            window = desktop
            displayedScreen = displayID
        }
        isStarting = false
    }

    private static func pixelSize(of screen: NSScreen) -> PixelSize {
        let bounds = screen.convertRectToBacking(screen.frame)
        return PixelSize(width: max(1, Int(bounds.width.rounded())),
                         height: max(1, Int(bounds.height.rounded()))).preview(maxEdge: 8192)
    }

    private static func screen(with id: NSNumber) -> NSScreen? {
        NSScreen.screens.first { identifier(for: $0) == id }
    }

    private static func identifier(for screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    private static func requireIdentifier(for screen: NSScreen) throws -> NSNumber {
        guard let id = identifier(for: screen) else { throw PlaybackError.screenUnavailable }
        return id
    }
}

private final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private enum PlaybackError: LocalizedError {
    case screenUnavailable

    var errorDescription: String? { "Экран для обоев недоступен." }
}
