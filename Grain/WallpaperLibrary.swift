import SwiftUI

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private var images: [Wallpaper: CGImage] = [:]
    private var order: [Wallpaper] = []
    private var pending: [Wallpaper: Task<CGImage?, Never>] = [:]

    subscript(_ wallpaper: Wallpaper) -> CGImage? { images[wallpaper] }

    func image(for wallpaper: Wallpaper) async -> CGImage? {
        if let image = images[wallpaper] { return image }
        if let task = pending[wallpaper] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> CGImage? in
            let size = PixelSize(width: 256, height: 144)
            return try? await WallpaperRenderer.shared.value.render(wallpaper, size: size, aspect: size.aspect)
        }
        pending[wallpaper] = task
        let image = await task.value
        pending[wallpaper] = nil
        if let image {
            if order.count >= 192 { images.removeValue(forKey: order.removeFirst()) }
            images[wallpaper] = image
            order.append(wallpaper)
        }
        return image
    }
}

struct WallpaperCard: View {
    let name: String
    let wallpaper: Wallpaper
    var subtitle: String? = nil
    let selected: Bool
    let action: () -> Void

    @State private var thumbnail: (key: Wallpaper, image: CGImage)?

    private var cardDescription: String {
        ([name] + (subtitle.map { [$0] } ?? [])
            + [wallpaper.colors.map(\.hex).joined(separator: ", ")]).joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { geometry in
                    if let thumbnail = thumbnail?.key == wallpaper ? thumbnail?.image : ThumbnailCache.shared[wallpaper] {
                        Image(decorative: thumbnail, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    } else {
                        Color.primary.opacity(0.04)
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(name)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(2, reservesSpace: true)
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))

                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 4) {
                        ForEach(wallpaper.colors) { color in
                            Circle()
                                .fill(color.color)
                                .strokeBorder(.white.opacity(0.25))
                                .frame(width: 8, height: 8)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.primary.opacity(0.05))
            .clipShape(.rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.12)))
            }
        }
        .buttonStyle(.plain)
        .help(cardDescription)
        .accessibilityValue(cardDescription)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: wallpaper) {
            guard !Task.isCancelled, let image = await ThumbnailCache.shared.image(for: wallpaper),
                  !Task.isCancelled else { return }
            thumbnail = (wallpaper, image)
        }
    }
}

struct HSLColorEditor: View {
    @Binding var color: PaletteColor
    @State private var hsl: HSL

    init(color: Binding<PaletteColor>) {
        _color = color
        _hsl = State(initialValue: color.wrappedValue.hsl)
    }

    var body: some View {
        VStack(spacing: 12) {
            slider(tr("hue"), keyPath: \.hue, units: "°", multiplier: 360,
                   stops: (0...6).map { HSL(hue: Double($0) / 6, saturation: 1, lightness: 0.5).color.color })
            slider(tr("saturation"), keyPath: \.saturation, stops: colors(along: \.saturation))
            slider(tr("lightness"), keyPath: \.lightness, stops: colors(along: \.lightness))
            Divider()
            ColorPicker(tr("picker"), selection: Binding(
                get: { color.color },
                set: { if let selection = PaletteColor(color: $0) { color = selection } }
            ), supportsOpacity: false)
        }
        .padding(16)
        .frame(width: 234)
        .onChange(of: color) { _, value in
            if value != hsl.color { hsl = value.hsl }
        }
    }

    private func slider(_ label: String, keyPath: WritableKeyPath<HSL, Double>,
                        units: String = "%", multiplier: Double = 100, stops: [Color]) -> some View {
        let value = Binding(get: { hsl[keyPath: keyPath] }, set: {
            hsl[keyPath: keyPath] = $0
            color = hsl.color
        })
        return VStack(spacing: 3) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int((value.wrappedValue * multiplier).rounded()))\(units)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Slider(value: value, in: 0...1) { Text(label) }
                .labelsHidden()
            LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
                .frame(height: 3)
                .clipShape(.capsule)
                .accessibilityHidden(true)
        }
        .font(.system(size: 12))
    }

    private func colors(along keyPath: WritableKeyPath<HSL, Double>) -> [Color] {
        [0.0, 0.5, 1.0].map { value in
            var stop = hsl
            stop[keyPath: keyPath] = value
            return stop.color.color
        }
    }
}
