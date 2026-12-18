import Foundation
import CoreGraphics

@main
struct GalleryCheck {
    @MainActor static func main() async throws {
        let presets = Wallpaper.presets
        precondition(Set(presets.map(\.name)).count == presets.count)
        let developer = Wallpaper.presetGroups.first { $0.title == "groupDev" }!.items
        precondition(developer.count == 47 && developer.allSatisfy { $0.wallpaper.colors.count == 7 })
        let cache = ThumbnailCache.shared
        for item in presets {
            let art = item.wallpaper
            let restored = try JSONDecoder().decode(Wallpaper.self, from: JSONEncoder().encode(art))
            guard let image = await cache.image(for: art) else { fatalError(item.name) }
            precondition(cache[restored] === image)
        }
        var art = developer[0].wallpaper
        let input = art.colors.map(\.hex).joined(separator: ",")
        precondition(art.importPalette(input))
        let twelve = (0..<12).map { String(format: "#%06X", $0 * 0x12345) }.joined(separator: ",")
        precondition(art.importPalette(twelve) && art.colors.count == 12)
        precondition(!art.importPalette(twelve + ",#FFFFFF"))
        precondition(!art.importPalette(input + ",#FFFFFF"))
        let renderer = try await WallpaperRenderer.shared.value
        let size = PixelSize(width: 640, height: 360)
        let preview = try await renderer.render(art, size: size, aspect: size.aspect, meshMaxEdge: 320)
        precondition(preview.width == size.width)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: output) }
        try await renderer.writePNG(art, size: size, to: output)
        let png = try Data(contentsOf: output)
        art.colors.removeLast()
        try await renderer.writePNG(art, size: size, to: output)
        let six = try Data(contentsOf: output)
        precondition(png != six)
        print("PASS: \(presets.count) thumbnails, cache reuse, palette limits, preview and PNG")
    }
}
