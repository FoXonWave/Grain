import Foundation
import CoreGraphics

@main
struct GalleryCheck {
    @MainActor static func main() async throws {
        let presets = Wallpaper.presets
        precondition(Set(presets.map(\.name)).count == presets.count)
        precondition(Wallpaper.presetGroups.last?.title == "groupDev")
        let developer = Wallpaper.presetGroups.first { $0.title == "groupDev" }!.items
        precondition(developer.count == 47 && developer.allSatisfy {
            $0.wallpaper.colors.count == 7 && $0.wallpaper.colors[0].usage == 80
        })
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
        let legacyColor = try JSONDecoder().decode(PaletteColor.self, from: JSONEncoder().encode(UInt32(0xED625D)))
        precondition(legacyColor.usage == 50)
        var weightedColor = PaletteColor(0xED625D)
        weightedColor.updateUsage(to: 80)
        let restoredColor = try JSONDecoder().decode(PaletteColor.self, from: JSONEncoder().encode(weightedColor))
        precondition(restoredColor.usage == 80 && restoredColor.value == weightedColor.value)
        let renderer = try await WallpaperRenderer.shared.value
        let size = PixelSize(width: 640, height: 360)
        let preview = try await renderer.render(art, size: size, aspect: size.aspect, meshMaxEdge: 320)
        precondition(preview.width == size.width)
        var balanced = developer[0].wallpaper
        balanced.colors[0].updateUsage(to: 50)
        let weightedOutput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-weighted.png")
        let balancedOutput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-balanced.png")
        defer {
            try? FileManager.default.removeItem(at: weightedOutput)
            try? FileManager.default.removeItem(at: balancedOutput)
        }
        try await renderer.writePNG(developer[0].wallpaper, size: size, to: weightedOutput)
        try await renderer.writePNG(balanced, size: size, to: balancedOutput)
        let weightedPNG = try Data(contentsOf: weightedOutput)
        let balancedPNG = try Data(contentsOf: balancedOutput)
        precondition(weightedPNG != balancedPNG)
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
