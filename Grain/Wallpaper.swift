import AppKit
import SwiftUI

struct PaletteColor: Identifiable, Hashable, Codable, Sendable {
    let id = UUID()
    private(set) var value: UInt32
    private(set) var usage: Int

    static func == (left: PaletteColor, right: PaletteColor) -> Bool {
        left.value == right.value && left.usage == right.usage
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
        hasher.combine(usage)
    }

    mutating func update(from color: PaletteColor) {
        value = color.value
    }

    mutating func updateUsage(to usage: Int) {
        self.usage = min(100, max(0, usage))
    }

    init(_ value: UInt32, usage: Int = 50) {
        self.value = value & 0xFFFFFF
        self.usage = min(100, max(0, usage))
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(),
           let value = try? container.decode(UInt32.self) {
            guard value <= 0xFFFFFF else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a 24-bit RGB color")
            }
            self.init(value)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decode(UInt32.self, forKey: .value)
        let usage = try container.decodeIfPresent(Int.self, forKey: .usage) ?? 50
        guard value <= 0xFFFFFF else {
            throw DecodingError.dataCorruptedError(forKey: .value, in: container,
                                                   debugDescription: "Expected a 24-bit RGB color")
        }
        guard (0...100).contains(usage) else {
            throw DecodingError.dataCorruptedError(forKey: .usage, in: container,
                                                   debugDescription: "Expected color usage from 0 to 100")
        }
        self.init(value, usage: usage)
    }

    func encode(to encoder: Encoder) throws {
        if usage == 50 {
            var container = encoder.singleValueContainer()
            try container.encode(value)
        } else {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(value, forKey: .value)
            try container.encode(usage, forKey: .usage)
        }
    }

    private enum CodingKeys: String, CodingKey { case value, usage }

    init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { String(repeating: $0, count: 2) }.joined() }
        guard digits.utf8.count == 6, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16) else { return nil }
        self.init(value)
    }

    init?(color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let bytes = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
            UInt32((min(max($0, 0), 1) * 255).rounded())
        }
        self.init((bytes[0] << 16) | (bytes[1] << 8) | bytes[2])
    }

    var hex: String { String(format: "#%06X", value) }

    var rgb: SIMD4<Float> {
        let channels = SIMD4(Float(value >> 16), Float((value >> 8) & 255), Float(value & 255), 255) / 255
        return SIMD4(channels.x, channels.y, channels.z, Float(usage) / 100)
    }

    var color: Color {
        Color(.sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }

    var luminance: Double {
        let channels = rgb
        let linear = [channels.x, channels.y, channels.z].map { channel in
            let value = Double(channel)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    var hsl: HSL {
        let red = Double(rgb.x)
        let green = Double(rgb.y)
        let blue = Double(rgb.z)
        let high = max(red, green, blue)
        let low = min(red, green, blue)
        let lightness = (high + low) / 2
        let difference = high - low
        guard difference > 0 else { return HSL(hue: 0, saturation: 0, lightness: lightness) }

        let sector: Double
        if high == red {
            sector = (green - blue) / difference
        } else if high == green {
            sector = 2 + (blue - red) / difference
        } else {
            sector = 4 + (red - green) / difference
        }
        let saturation = difference / (lightness < 0.5 ? high + low : 2 - high - low)
        return HSL(hue: (sector + 6).truncatingRemainder(dividingBy: 6) / 6,
                   saturation: saturation, lightness: lightness)
    }
}

struct HSL {
    var hue: Double
    var saturation: Double
    var lightness: Double

    var chroma: Double { saturation * (1 - abs(2 * lightness - 1)) }

    var color: PaletteColor {
        let hue = hue - floor(hue)
        let amplitude = saturation * min(lightness, 1 - lightness)
        let channels = [0.0, 8, 4].map { offset in
            let phase = (offset + 12 * hue).truncatingRemainder(dividingBy: 12)
            let value = lightness - amplitude * max(-1, min(phase - 3, 9 - phase, 1))
            return UInt32((min(1, max(0, value)) * 255).rounded())
        }
        return PaletteColor((channels[0] << 16) | (channels[1] << 8) | channels[2])
    }
}

struct Wallpaper: Hashable, Codable, Sendable {
    static let colorRange = 2...12
    static let grainSizeRange: ClosedRange<Double> = 1...8

    var colors: [PaletteColor]
    var chaos: Double
    var grain: Double
    var grainSize: Double
    var grainDensity: Double
    var grainVariance: Double
    var grainLevelBlack: Double
    var grainLevelGamma: Double
    var grainLevelWhite: Double
    var seed: Int

    init(_ colors: [UInt32], chaos: Double, grain: Double, seed: Int) {
        self.init(colors: colors.map { PaletteColor($0) }, chaos: chaos, grain: grain, seed: seed)
    }

    private init(colors: [PaletteColor], chaos: Double, grain: Double, seed: Int,
                 grainSize: Double = 1, grainDensity: Double = 1, grainVariance: Double = 0,
                 grainLevelBlack: Double = 0, grainLevelGamma: Double = 1, grainLevelWhite: Double = 1) {
        self.colors = colors
        self.chaos = chaos
        self.grain = grain
        self.grainSize = grainSize
        self.grainDensity = grainDensity
        self.grainVariance = grainVariance
        self.grainLevelBlack = grainLevelBlack
        self.grainLevelGamma = grainLevelGamma
        self.grainLevelWhite = grainLevelWhite
        self.seed = seed
    }

    private enum CodingKeys: String, CodingKey {
        case colors, chaos, grain, grainSize, grainDensity, grainVariance, grainLevelBlack, grainLevelGamma, grainLevelWhite, seed
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let colors = try values.decode([PaletteColor].self, forKey: .colors)
        let chaos = try values.decode(Double.self, forKey: .chaos)
        let grain = try values.decode(Double.self, forKey: .grain)
        let grainSize = try values.decodeIfPresent(Double.self, forKey: .grainSize) ?? 1
        let grainDensity = try values.decodeIfPresent(Double.self, forKey: .grainDensity) ?? 1
        let grainVariance = try values.decodeIfPresent(Double.self, forKey: .grainVariance) ?? 0
        let grainLevelBlack = try values.decodeIfPresent(Double.self, forKey: .grainLevelBlack) ?? 0
        let grainLevelGamma = try values.decodeIfPresent(Double.self, forKey: .grainLevelGamma) ?? 1
        let grainLevelWhite = try values.decodeIfPresent(Double.self, forKey: .grainLevelWhite) ?? 1
        let seed = try values.decode(Int.self, forKey: .seed)
        guard Wallpaper.colorRange.contains(colors.count), (0...1).contains(chaos), (0...1).contains(grain),
              Self.grainSizeRange.contains(grainSize), (0...1).contains(grainDensity),
              (0...1).contains(grainVariance), (0...1).contains(grainLevelBlack),
              (0.05...5).contains(grainLevelGamma), (0...1).contains(grainLevelWhite),
              (1...99_998).contains(seed) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid wallpaper parameters"))
        }
        self.init(colors: colors, chaos: chaos, grain: grain, seed: seed, grainSize: grainSize,
                  grainDensity: grainDensity, grainVariance: grainVariance,
                  grainLevelBlack: grainLevelBlack, grainLevelGamma: grainLevelGamma,
                  grainLevelWhite: grainLevelWhite)
    }

    typealias Preset = (name: String, wallpaper: Wallpaper, accentIndex: Int)

    static let presetGroups: [(title: String, items: [Preset])] = [
        ("groupColors", colorPresets),
        ("groupColorful", colorfulPresets),
        ("groupHolidays", holidayPresets),
        ("groupSeasons", seasonPresets),
        ("groupTime", timePresets),
        ("groupPantone", pantonePresets),
        ("groupDev", developerPresets)
    ]

    static let presets = presetGroups.flatMap(\.items)

    private static let colorPresets: [Preset] = [
        ("Coral & Teal", Wallpaper([0xED625D, 0x42B6C6, 0xF79F88, 0xB2DFE6, 0x03232D], chaos: 0.50, grain: 0.50, seed: 42), 0),
        ("Starry Night Cobalt", Wallpaper([0x122B52, 0x1B4F91, 0x2F6F96, 0xF4C541, 0xE8A33D], chaos: 0.63, grain: 0.58, seed: 1889), 3),
        ("Midnight Aurora", Wallpaper([0x081426, 0x134E6F, 0x2EC4B6, 0x7B2CBF, 0x0B0F1A], chaos: 0.58, grain: 0.42, seed: 108), 2),
        ("Peach Horizon", Wallpaper([0xFF6B6B, 0xFFB56B, 0xFFE5B4, 0xC06C84, 0x2B193D], chaos: 0.42, grain: 0.48, seed: 217), 1),
        ("Nordic Frost", Wallpaper([0x1B263B, 0x415A77, 0x778DA9, 0xA9D6E5, 0x0D1B2A], chaos: 0.36, grain: 0.40, seed: 314), 2),
        ("Velvet Dusk", Wallpaper([0x140C1C, 0x4A1942, 0x893168, 0xE86A92, 0xF7B267], chaos: 0.62, grain: 0.52, seed: 512), 3),
        ("Emerald Mist", Wallpaper([0x05201C, 0x0F5132, 0x20A39E, 0x9EF0C8, 0x071A18], chaos: 0.48, grain: 0.45, seed: 641), 2),
        ("Solar Flare", Wallpaper([0x1A090D, 0x9E1B32, 0xEB5E28, 0xF7B801, 0xFFD166], chaos: 0.66, grain: 0.55, seed: 733), 3),
        ("Cyber Lavender", Wallpaper([0x120D26, 0x3D2C8D, 0x916BBF, 0xF28482, 0x78DCE8], chaos: 0.54, grain: 0.44, seed: 809), 2),
        ("Moss & Gold", Wallpaper([0x111A14, 0x2D4739, 0x5C7A52, 0xD4A373, 0xFAEDCD], chaos: 0.45, grain: 0.56, seed: 915), 2),
        ("Rose Quartz", Wallpaper([0x2B1E2E, 0x7A4988, 0xD883A3, 0xF6C6D0, 0x9AD1D4], chaos: 0.38, grain: 0.46, seed: 1024), 3),
        ("Abyssal Ink", Wallpaper([0x05070E, 0x0F1E3A, 0x1E3A5F, 0x3A86FF, 0x09111F], chaos: 0.44, grain: 0.38, seed: 1188), 3),
        ("Terracotta Sea", Wallpaper([0x1C2541, 0x3A506B, 0x5BC0BE, 0xE07A5F, 0xF2CC8F], chaos: 0.52, grain: 0.54, seed: 1337), 3),
        ("Ember & Slate", Wallpaper([0xF26B2B, 0x9CB3AA, 0x6C8B90, 0x34505F, 0x1D2A35], chaos: 0.50, grain: 0.50, seed: 1487), 0),
    ]

    private static let colorfulPresets: [Preset] = [
        ("Fireworks", Wallpaper([0xFF2E7E, 0xFFB020, 0x2BD9FE, 0x7C3AED, 0x0A0F2E], chaos: 0.64, grain: 0.54, seed: 1717), 0),
        ("Laser Lime", Wallpaper([0xC6FF00, 0x006B45, 0x111029, 0x00FFC6, 0x843AFF], chaos: 0.72, grain: 0.41, seed: 8011), 0),
        ("Magma Pop", Wallpaper([0xFF3B00, 0x500024, 0xFFCA00, 0xFA0067, 0x180013], chaos: 0.68, grain: 0.62, seed: 8059), 0),
        ("Electric Reef", Wallpaper([0x02165B, 0x00F5FF, 0xFF5B39, 0x004CFF, 0x00FFA3], chaos: 0.54, grain: 0.35, seed: 8081), 1),
        ("Ultraviolet Rush", Wallpaper([0x4200E9, 0xFF00AD, 0x130634, 0xC995FF, 0xFFF239], chaos: 0.81, grain: 0.51, seed: 8123), 1),
        ("Tropic Punch", Wallpaper([0xFF1660, 0xFF8F00, 0xFFEA00, 0x006C60, 0x13FF79], chaos: 0.59, grain: 0.44, seed: 8167), 2),
        ("Arcade Racer", Wallpaper([0xFF1431, 0x081329, 0x1558FF, 0xF4FAFF, 0x00BDFF], chaos: 0.48, grain: 0.39, seed: 8219), 4),
        ("Prism Riot", Wallpaper([0xFF00CD, 0xFF6800, 0xFEFF38, 0x00EA6A, 0x00B5FF, 0x5D11FF, 0x210036], chaos: 0.86, grain: 0.57, seed: 8233), 0),
    ]

    private static let developerPresets: [Preset] = [
        ("Dracula", Wallpaper([0x282A36, 0xF8F8F2, 0xBD93F9, 0xFF79C6, 0x50FA7B, 0x8BE9FD, 0xF1FA8C], chaos: 0.35, grain: 0.31, seed: 9001), 2),
        ("Dracula Alucard", Wallpaper([0xFFFBEB, 0x1F1F1F, 0x644AC9, 0xA3144D, 0x14710A, 0x036A96, 0x846E15], chaos: 0.46, grain: 0.38, seed: 9114), 3),
        ("Catppuccin Latte", Wallpaper([0xEFF1F5, 0x4C4F69, 0x8839EF, 0xD20F39, 0x40A02B, 0x1E66F5, 0xDF8E1D], chaos: 0.57, grain: 0.45, seed: 9227), 4),
        ("Catppuccin Frappé", Wallpaper([0x303446, 0xC6D0F5, 0xCA9EE6, 0xE78284, 0xA6D189, 0x8CAAEE, 0xE5C890], chaos: 0.37, grain: 0.52, seed: 9340), 5),
        ("Catppuccin Macchiato", Wallpaper([0x24273A, 0xCAD3F5, 0xC6A0F6, 0xED8796, 0xA6DA95, 0x8AADF4, 0xEED49F], chaos: 0.48, grain: 0.34, seed: 9453), 6),
        ("Catppuccin Mocha", Wallpaper([0x1E1E2E, 0xCDD6F4, 0xCBA6F7, 0xF38BA8, 0xA6E3A1, 0x89B4FA, 0xF9E2AF], chaos: 0.59, grain: 0.41, seed: 9566), 2),
        ("Nord", Wallpaper([0x2E3440, 0xECEFF4, 0xB48EAD, 0xBF616A, 0xA3BE8C, 0x88C0D0, 0xEBCB8B], chaos: 0.39, grain: 0.48, seed: 9679), 3),
        ("Nord Light", Wallpaper([0xECEFF4, 0x2E3440, 0xB48EAD, 0xBF616A, 0xA3BE8C, 0x5E81AC, 0xEBCB8B], chaos: 0.50, grain: 0.55, seed: 9792), 4),
        ("Gruvbox Dark", Wallpaper([0x282828, 0xEBDBB2, 0xD3869B, 0xFB4934, 0xB8BB26, 0x83A598, 0xFABD2F], chaos: 0.61, grain: 0.37, seed: 9905), 5),
        ("Gruvbox Light", Wallpaper([0xFBF1C7, 0x3C3836, 0x8F3F71, 0x9D0006, 0x79740E, 0x076678, 0xB57614], chaos: 0.41, grain: 0.44, seed: 10018), 6),
        ("Tokyo Night", Wallpaper([0x1A1B26, 0xC0CAF5, 0xBB9AF7, 0xF7768E, 0x9ECE6A, 0x7AA2F7, 0xE0AF68], chaos: 0.52, grain: 0.51, seed: 10131), 2),
        ("Tokyo Night Storm", Wallpaper([0x24283B, 0xC0CAF5, 0xBB9AF7, 0xF7768E, 0x9ECE6A, 0x7AA2F7, 0xE0AF68], chaos: 0.63, grain: 0.33, seed: 10244), 3),
        ("Tokyo Night Moon", Wallpaper([0x222436, 0xC8D3F5, 0xC099FF, 0xFF757F, 0xC3E88D, 0x82AAFF, 0xFFC777], chaos: 0.43, grain: 0.40, seed: 10357), 4),
        ("Tokyo Night Day", Wallpaper([0xE1E2E7, 0x3760BF, 0x7847BD, 0xF52A65, 0x587539, 0x2E7DE9, 0x8C6C3E], chaos: 0.54, grain: 0.47, seed: 10470), 5),
        ("Rosé Pine", Wallpaper([0x191724, 0xE0DEF4, 0xC4A7E7, 0xEB6F92, 0x31748F, 0x9CCFD8, 0xF6C177], chaos: 0.65, grain: 0.54, seed: 10583), 6),
        ("Rosé Pine Moon", Wallpaper([0x232136, 0xE0DEF4, 0xC4A7E7, 0xEA9A97, 0x3E8FB0, 0x9CCFD8, 0xF6C177], chaos: 0.45, grain: 0.36, seed: 10696), 2),
        ("Rosé Pine Dawn", Wallpaper([0xFAF4ED, 0x464261, 0x907AA9, 0xB4637A, 0x286983, 0x56949F, 0xEA9D34], chaos: 0.56, grain: 0.43, seed: 10809), 3),
        ("Ayu Dark", Wallpaper([0x0B0E14, 0xE6E1CF, 0xD2A6FF, 0xF07178, 0xAAD94C, 0x59C2FF, 0xFFB454], chaos: 0.36, grain: 0.50, seed: 10922), 4),
        ("Ayu Mirage", Wallpaper([0x1F2430, 0xCCCAC2, 0xD4BFFF, 0xF28779, 0xD5FF80, 0x73D0FF, 0xFFD173], chaos: 0.47, grain: 0.32, seed: 11035), 5),
        ("Ayu Light", Wallpaper([0xFCFCFC, 0x5C6166, 0xA37ACC, 0xE65050, 0x86B300, 0x399EE6, 0xF2AE49], chaos: 0.58, grain: 0.39, seed: 11148), 6),
        ("Solarized Dark", Wallpaper([0x002B36, 0x839496, 0x6C71C4, 0xDC322F, 0x859900, 0x268BD2, 0xB58900], chaos: 0.38, grain: 0.46, seed: 11261), 2),
        ("Solarized Light", Wallpaper([0xFDF6E3, 0x657B83, 0x6C71C4, 0xDC322F, 0x859900, 0x268BD2, 0xB58900], chaos: 0.49, grain: 0.53, seed: 11374), 3),
        ("One Dark", Wallpaper([0x282C34, 0xABB2BF, 0xC678DD, 0xE06C75, 0x98C379, 0x61AFEF, 0xE5C07B], chaos: 0.60, grain: 0.35, seed: 11487), 4),
        ("One Light", Wallpaper([0xFAFAFA, 0x383A42, 0xA626A4, 0xE45649, 0x50A14F, 0x4078F2, 0xC18401], chaos: 0.40, grain: 0.42, seed: 11600), 5),
        ("Monokai", Wallpaper([0x272822, 0xF8F8F2, 0xAE81FF, 0xF92672, 0xA6E22E, 0x66D9EF, 0xE6DB74], chaos: 0.51, grain: 0.49, seed: 11713), 6),
        ("Monokai Pro", Wallpaper([0x2D2A2E, 0xFCFCFA, 0xAB9DF2, 0xFF6188, 0xA9DC76, 0x78DCE8, 0xFFD866], chaos: 0.62, grain: 0.31, seed: 11826), 2),
        ("Monokai Pro Machine", Wallpaper([0x273136, 0xF2FFFC, 0xBAA0F8, 0xFF6D7E, 0xA2E57B, 0x7CD5F1, 0xFFED72], chaos: 0.42, grain: 0.38, seed: 11939), 3),
        ("Monokai Pro Octagon", Wallpaper([0x282A3A, 0xEAF2F1, 0xC39AC9, 0xFF657A, 0xBAD761, 0x9CD1BB, 0xFFD76D], chaos: 0.53, grain: 0.45, seed: 12052), 4),
        ("Monokai Pro Ristretto", Wallpaper([0x2C2525, 0xFFF1F3, 0xA8A9EB, 0xFD6883, 0xADDA78, 0x85DACC, 0xF9CC6C], chaos: 0.64, grain: 0.52, seed: 12165), 5),
        ("Monokai Pro Spectrum", Wallpaper([0x222222, 0xF7F1FF, 0x948AE3, 0xFC618D, 0x7BD88F, 0x5AD4E6, 0xFCE566], chaos: 0.44, grain: 0.34, seed: 12278), 6),
        ("Monokai Pro Classic", Wallpaper([0x272822, 0xFDFFF1, 0xAE81FF, 0xF92672, 0xA6E22E, 0x66D9EF, 0xE6DB74], chaos: 0.55, grain: 0.41, seed: 12391), 2),
        ("Monokai Pro Light", Wallpaper([0xFAF4F2, 0x29242A, 0x7058BE, 0xE14775, 0x269D69, 0x1C8CA8, 0xCC7A0A], chaos: 0.35, grain: 0.48, seed: 12504), 3),
        ("Monokai Pro Sun", Wallpaper([0xF8EFE7, 0x2C232E, 0x6851A2, 0xCE4770, 0x218871, 0x2473B6, 0xB16803], chaos: 0.46, grain: 0.55, seed: 12617), 4),
        ("Kanagawa Wave", Wallpaper([0x1F1F28, 0xDCD7BA, 0x957FB8, 0xE46876, 0x98BB6C, 0x7E9CD8, 0xE6C384], chaos: 0.57, grain: 0.37, seed: 12730), 5),
        ("Everforest Dark Hard", Wallpaper([0x272E33, 0xD3C6AA, 0xD699B6, 0xE67E80, 0xA7C080, 0x7FBBB3, 0xDBBC7F], chaos: 0.37, grain: 0.44, seed: 12843), 6),
        ("Everforest Dark Medium", Wallpaper([0x2D353B, 0xD3C6AA, 0xD699B6, 0xE67E80, 0xA7C080, 0x7FBBB3, 0xDBBC7F], chaos: 0.48, grain: 0.51, seed: 12956), 2),
        ("Everforest Dark Soft", Wallpaper([0x333C43, 0xD3C6AA, 0xD699B6, 0xE67E80, 0xA7C080, 0x7FBBB3, 0xDBBC7F], chaos: 0.59, grain: 0.33, seed: 13069), 3),
        ("Everforest Light Hard", Wallpaper([0xFFFBEF, 0x5C6A72, 0xDF69BA, 0xF85552, 0x8DA101, 0x3A94C5, 0xDFA000], chaos: 0.39, grain: 0.40, seed: 13182), 4),
        ("Everforest Light Medium", Wallpaper([0xFDF6E3, 0x5C6A72, 0xDF69BA, 0xF85552, 0x8DA101, 0x3A94C5, 0xDFA000], chaos: 0.50, grain: 0.47, seed: 13295), 5),
        ("Everforest Light Soft", Wallpaper([0xF3EAD3, 0x5C6A72, 0xDF69BA, 0xF85552, 0x8DA101, 0x3A94C5, 0xDFA000], chaos: 0.61, grain: 0.54, seed: 13408), 6),
        ("Nightfox", Wallpaper([0x192330, 0xCDCECF, 0x9D79D6, 0xC94F6D, 0x81B29A, 0x719CD6, 0xDBC074], chaos: 0.41, grain: 0.36, seed: 13521), 2),
        ("Dayfox", Wallpaper([0xF6F2EE, 0x3D2B5A, 0x6E33CE, 0xA5222F, 0x396847, 0x2848A9, 0xAC5402], chaos: 0.52, grain: 0.43, seed: 13634), 3),
        ("Dawnfox", Wallpaper([0xFAF4ED, 0x575279, 0x907AA9, 0xB4637A, 0x618774, 0x286983, 0xEA9D34], chaos: 0.63, grain: 0.50, seed: 13747), 4),
        ("Duskfox", Wallpaper([0x232136, 0xE0DEF4, 0xC4A7E7, 0xEB6F92, 0xA3BE8C, 0x569FBA, 0xF6C177], chaos: 0.43, grain: 0.32, seed: 13860), 5),
        ("Nordfox", Wallpaper([0x2E3440, 0xCDCECF, 0xB48EAD, 0xBF616A, 0xA3BE8C, 0x81A1C1, 0xEBCB8B], chaos: 0.54, grain: 0.39, seed: 13973), 6),
        ("Terafox", Wallpaper([0x152528, 0xE6EAEA, 0xAD5C7C, 0xE85C51, 0x7AA4A1, 0x5A93AA, 0xFDA47F], chaos: 0.65, grain: 0.46, seed: 14086), 2),
        ("Carbonfox", Wallpaper([0x161616, 0xF2F4F8, 0xBE95FF, 0xEE5396, 0x25BE6A, 0x78A9FF, 0x08BDBA], chaos: 0.45, grain: 0.53, seed: 14199), 3),
    ].map { preset in
        var wallpaper = preset.1
        wallpaper.colors[0].updateUsage(to: 80)
        return (name: preset.0, wallpaper: wallpaper, accentIndex: preset.2)
    }

    private static let holidayPresets: [Preset] = [
        ("Lunar New Year", Wallpaper([0x570719, 0xD71929, 0xFFB923, 0xFFE7A0, 0x921123], chaos: 0.59, grain: 0.44, seed: 4141), 2),
        ("Easter", Wallpaper([0xB9A6E5, 0xFFCFDD, 0xFFF0A3, 0xAFE4CA, 0x85B5D9], chaos: 0.25, grain: 0.29, seed: 4187), 0),
        ("Halloween", Wallpaper([0x100C18, 0x6C288F, 0xFF7417, 0x351A41, 0x0C1615], chaos: 0.83, grain: 0.78, seed: 1031), 2),
        ("Valentine's Day", Wallpaper([0x680F32, 0xDE245D, 0xFFA3B8, 0xFFE0D9, 0xA42149], chaos: 0.33, grain: 0.36, seed: 214), 1),
        ("St. Patrick's Day", Wallpaper([0x06382A, 0x009B61, 0x8DCF5A, 0xFFD269, 0x12512B], chaos: 0.48, grain: 0.42, seed: 317), 1),
        ("Thanksgiving", Wallpaper([0x52231D, 0xBA4925, 0xE79026, 0xF5D79C, 0x626337], chaos: 0.46, grain: 0.63, seed: 1126), 2),
        ("Holi", Wallpaper([0xFA1688, 0x00BCD4, 0xFFD21B, 0x7C23C6, 0xFF6426, 0x68CB4A], chaos: 0.89, grain: 0.71, seed: 4327), 0),
        ("Christmas", Wallpaper([0xA61C2E, 0x1E6B3C, 0xD9A441, 0xF2E8CF, 0x0E3524], chaos: 0.56, grain: 0.50, seed: 1609), 2),
    ]

    private static let seasonPresets: [Preset] = [
        ("Spring", Wallpaper([0xF28BB4, 0x7CC46A, 0xFFD93D, 0x63B8E8, 0x1F7A4D], chaos: 0.40, grain: 0.44, seed: 1823), 0),
        ("Summer", Wallpaper([0xFFC53D, 0xFF7A59, 0x2EC4B6, 0x3A86FF, 0xFFF1D6], chaos: 0.52, grain: 0.50, seed: 1931), 1),
        ("Autumn", Wallpaper([0xD95D26, 0xA63D2F, 0xE9C46A, 0x6A7F3F, 0x3B2A20], chaos: 0.58, grain: 0.52, seed: 2039), 0),
        ("Winter", Wallpaper([0xDFF4FF, 0x8EC9E8, 0x2A6FA1, 0x0F2A44, 0xB8C5D6], chaos: 0.22, grain: 0.72, seed: 2147), 2),
    ]

    private static let pantonePresets: [Preset] = [
        ("2027 · Aqua Splash", Wallpaper([0x85CED1, 0x12364F, 0x328A99, 0xDFFAF3, 0x4586A1], chaos: 0.44, grain: 0.38, seed: 38513), 0),
        ("2026 · Cloud Dancer", Wallpaper([0xF0EEE9, 0xB6C4C8, 0xFFFCFA, 0xD8D2CD, 0x979FAE], chaos: 0.18, grain: 0.22, seed: 38494), 0),
        ("2025 · Mocha Mousse", Wallpaper([0xA47864, 0x482E2A, 0xD7B69D, 0xF5E3CF, 0x754435], chaos: 0.37, grain: 0.55, seed: 38475), 0),
        ("2024 · Peach Fuzz", Wallpaper([0xFFBE98, 0xF88669, 0xFFE0C0, 0xCE737A, 0xFFF0D9], chaos: 0.28, grain: 0.34, seed: 38456), 0),
        ("2023 · Viva Magenta", Wallpaper([0xBB2649, 0x510D32, 0xEB5573, 0xFFB1A9, 0x890E44], chaos: 0.67, grain: 0.49, seed: 38437), 0),
        ("2022 · Very Peri", Wallpaper([0x6667AB, 0x302956, 0xABA6EE, 0x9080C6, 0xC5D7F8], chaos: 0.48, grain: 0.45, seed: 38418), 0),
        ("2021 · Ultimate Gray + Illuminating", Wallpaper([0x939597, 0xF5DF4D, 0x474A53, 0xFFF6AB, 0xB1B2B7], chaos: 0.52, grain: 0.58, seed: 38399), 1),
        ("2020 · Classic Blue", Wallpaper([0x0F4C81, 0x051D3A, 0x347CB3, 0x9BD0E2, 0x173468], chaos: 0.40, grain: 0.39, seed: 38380), 0),
        ("2019 · Living Coral", Wallpaper([0xFF6F61, 0xC53E55, 0xFFADA1, 0xFFDDAF, 0x7E2435], chaos: 0.59, grain: 0.42, seed: 38361), 0),
        ("2018 · Ultra Violet", Wallpaper([0x5F4B8B, 0x190F3A, 0xA06DC6, 0x57357F, 0xD4ADF5], chaos: 0.63, grain: 0.57, seed: 38342), 0),
        ("2017 · Greenery", Wallpaper([0x88B04B, 0x2A5D34, 0xBDD682, 0xE5E9BA, 0x536F2A], chaos: 0.49, grain: 0.45, seed: 38323), 0),
        ("2016 · Rose Quartz + Serenity", Wallpaper([0xF7CAC9, 0x92A8D1, 0xEDE1F7, 0xFFF2E5, 0xAFA3C9], chaos: 0.26, grain: 0.30, seed: 38304), 0),
        ("2015 · Marsala", Wallpaper([0x955251, 0x50222B, 0xC68372, 0xE4B6A1, 0x663744], chaos: 0.39, grain: 0.62, seed: 38285), 0),
        ("2014 · Radiant Orchid", Wallpaper([0xB565A7, 0x562753, 0xDD9DBF, 0x945192, 0xFBC9E8], chaos: 0.54, grain: 0.41, seed: 38266), 0),
        ("2013 · Emerald", Wallpaper([0x009473, 0x034335, 0x41C7A8, 0xA1E3CE, 0x006D66], chaos: 0.51, grain: 0.37, seed: 38247), 0),
        ("2012 · Tangerine Tango", Wallpaper([0xDD4124, 0x8F241E, 0xFF9460, 0xFFD09B, 0xB23927], chaos: 0.68, grain: 0.51, seed: 38228), 0),
        ("2011 · Honeysuckle", Wallpaper([0xD94F70, 0x8F2452, 0xF78295, 0xFFBBA3, 0xF6D7CF], chaos: 0.42, grain: 0.38, seed: 38209), 0),
        ("2010 · Turquoise", Wallpaper([0x45B5AA, 0x125765, 0x86D9C6, 0x248796, 0xD5EED7], chaos: 0.40, grain: 0.47, seed: 38190), 0),
        ("2009 · Mimosa", Wallpaper([0xF0C05A, 0xBA692E, 0xFFE6A8, 0xF2A531, 0x995637], chaos: 0.46, grain: 0.53, seed: 38171), 0),
        ("2008 · Blue Iris", Wallpaper([0x5A5B9F, 0x2D305A, 0x8488CF, 0xC7B8E5, 0x374977], chaos: 0.58, grain: 0.48, seed: 38152), 0),
        ("2007 · Chili Pepper", Wallpaper([0x9B1B30, 0x45101E, 0xE14633, 0xBF273B, 0xF28767], chaos: 0.70, grain: 0.61, seed: 38133), 0),
        ("2006 · Sand Dollar", Wallpaper([0xDECDBE, 0x9A827A, 0xF2E9DD, 0xB7A391, 0xEBDAC2], chaos: 0.24, grain: 0.58, seed: 38114), 0),
        ("2005 · Blue Turquoise", Wallpaper([0x53B0AE, 0x1B536B, 0x9BD5CC, 0x367D8D, 0xC1E8DC], chaos: 0.33, grain: 0.42, seed: 38095), 0),
        ("2004 · Tigerlily", Wallpaper([0xE2583E, 0x9C3125, 0xFF865B, 0xFFBF80, 0x61233B], chaos: 0.56, grain: 0.55, seed: 38076), 0),
        ("2003 · Aqua Sky", Wallpaper([0x7BC4C4, 0x40889F, 0xC5F0E7, 0x62ADC8, 0xECF7EB], chaos: 0.31, grain: 0.28, seed: 38057), 0),
        ("2002 · True Red", Wallpaper([0xBF1932, 0x670718, 0xEB393E, 0xF68D73, 0x990D26], chaos: 0.65, grain: 0.43, seed: 38038), 0),
        ("2001 · Fuchsia Rose", Wallpaper([0xC74375, 0x6B264F, 0xEF83AD, 0x993473, 0xFEC0CB], chaos: 0.54, grain: 0.50, seed: 38019), 0),
        ("2000 · Cerulean", Wallpaper([0x9BB7D4, 0x4E729F, 0xDFE9F3, 0x7595C4, 0xB3CADD], chaos: 0.32, grain: 0.33, seed: 38000), 0),
    ]

    private static let timePresets: [Preset] = {
        let settings: [(hour: Int, chaos: Double, grain: Double)] = [
            (0, 0.35, 0.62), (5, 0.24, 0.27), (6, 0.39, 0.32), (9, 0.22, 0.24),
            (12, 0.43, 0.30), (16, 0.38, 0.37), (17, 0.42, 0.45), (18, 0.61, 0.53),
            (19, 0.49, 0.58), (20, 0.30, 0.51), (22, 0.36, 0.68)
        ]
        return settings.compactMap { setting in
            guard let phase = dayPhases.first(where: { $0.hour == setting.hour }) else { return nil }
            let art = Wallpaper(timePalettes[phase.hour], chaos: setting.chaos, grain: setting.grain,
                                seed: 3001 + phase.hour * 97)
            return (phase.name, art, phase.accent)
        }
    }()

    static let dayPhases: [(name: String, hour: Int, accent: Int)] = [
        ("Midnight", 0, 3), ("Late Night", 1, 2), ("Pre-dawn", 4, 2), ("Dawn", 5, 2),
        ("Sunrise", 6, 2), ("Early Morning", 7, 2), ("Morning", 9, 1), ("Late Morning", 11, 1),
        ("Noon / Midday", 12, 1), ("Afternoon", 13, 1), ("Late Afternoon", 16, 2),
        ("Golden Hour", 17, 2), ("Sunset", 18, 2), ("Dusk", 19, 2), ("Evening", 20, 2), ("Night", 22, 3)
    ]

    private static let timePalettes: [[UInt32]] = [
        [0x060B1D, 0x182849, 0x335880, 0x447C87, 0x0B112A],
        [0x050919, 0x132042, 0x2A4772, 0x376A77, 0x0A0D23],
        [0x07091C, 0x171F43, 0x304277, 0x375A76, 0x0C0D27],
        [0x0F1230, 0x262853, 0x425785, 0x526A8B, 0x191530],
        [0x191D42, 0x454170, 0x876088, 0x687FA2, 0x272344],
        [0x353360, 0x7D648F, 0xED9291, 0xF9C4AA, 0x405979],
        [0x584D78, 0xC67179, 0xFF994E, 0xFFDF97, 0x537998],
        [0x54799C, 0xD39A8B, 0xFFC57B, 0xFFE6BB, 0x638DA4],
        [0x508BAD, 0x9DBAC5, 0xFFD89B, 0xFFF0D7, 0x497A91],
        [0x3D86B2, 0x82C1D7, 0xFFE0AB, 0xFFF4DA, 0x356984],
        [0x267EB6, 0x72BEDF, 0xFFE8BC, 0xF2FBFF, 0x33688C],
        [0x1679B8, 0x5ABBE4, 0xFFEFCC, 0xE6FAFF, 0x286893],
        [0x076BB2, 0x42B9E6, 0xFFF4D0, 0xF6FDFF, 0x195C89],
        [0x126DAA, 0x56B8DC, 0xFFE9BE, 0xE3F7F9, 0x225F80],
        [0x22749D, 0x6FB7CB, 0xFFDBA2, 0xE2F4EC, 0x305E76],
        [0x407695, 0x90B4BB, 0xFFCE8C, 0xFFE9C5, 0x425B76],
        [0x596981, 0xBC9586, 0xFFB765, 0xFFDEA4, 0x474D69],
        [0x644569, 0xD27C52, 0xFFAB33, 0xFFDF81, 0x443253],
        [0x482658, 0xAE3F64, 0xFF623B, 0xFFB35E, 0x30264E],
        [0x272250, 0x6B4178, 0xDB5B72, 0xF89B82, 0x222344],
        [0x161D43, 0x433A70, 0x9A608E, 0xAD85A4, 0x141D3B],
        [0x101836, 0x2C3263, 0x62538A, 0x7189A9, 0x0B1631],
        [0x08152E, 0x192E54, 0x36607D, 0x519698, 0x09132A],
        [0x061027, 0x17294C, 0x305A75, 0x46888B, 0x0B122C]
    ]

    static func timeOfDay(at date: Date = Date(), calendar: Calendar = .current) -> Wallpaper {
        timeOfDay(hour: calendar.component(.hour, from: date))
    }

    static func timeOfDay(hour: Int) -> Wallpaper {
        let index = (hour % 24 + 24) % 24
        return Wallpaper(timePalettes[index], chaos: 0.50, grain: 0.48, seed: 777)
    }

    static func timePhaseName(forHour hour: Int) -> String {
        let index = (hour % 24 + 24) % 24
        return dayPhases.last { $0.hour <= index }?.name ?? "Midnight"
    }

    var suggestedName: String {
        let families = ["Coral", "Amber", "Honey", "Lime", "Fern", "Jade",
                        "Teal", "Azure", "Indigo", "Violet", "Orchid", "Rose"]
        let ranked = colors.map(\.hsl).sorted { $0.chroma > $1.chroma }
        guard let first = ranked.first else { return Date.now.formatted(date: .numeric, time: .omitted) }
        let light = ranked.map(\.lightness).reduce(0, +) / Double(ranked.count)
        let mood = light < 0.32 ? "Night" : light > 0.68 ? "Mist" : "Drift"
        guard first.chroma > 0.06 else { return "Silver " + mood }
        func family(_ color: HSL) -> String {
            families[Int((color.hue * 12).rounded()) % families.count]
        }
        let primary = family(first)
        if let second = ranked.first(where: { $0.chroma > 0.12 && family($0) != primary }) {
            return primary + " & " + family(second)
        }
        return primary + " " + mood
    }

    var interfaceAccent: PaletteColor {
        let palette = colors.map(\.value).sorted()
        var accent: PaletteColor
        if let preset = Self.presets.first(where: { $0.wallpaper.colors.map(\.value).sorted() == palette }) {
            accent = preset.wallpaper.colors[preset.accentIndex]
        } else if colors.count == 5, Self.accent(colors[1]).colors == colors {
            accent = colors[1]
        } else {
            accent = colors.max {
                ($0.hsl.chroma, $0.luminance) < ($1.hsl.chroma, $1.luminance)
            } ?? PaletteColor(0xFFFFFF)
        }

        var hsl = accent.hsl
        while accent.luminance < 0.235 {
            hsl.lightness = min(1, hsl.lightness + 0.025)
            accent = hsl.color
        }
        return accent
    }

    mutating func shuffle() {
        let offset = Int.random(in: 1..<99_998)
        stepLayout(by: offset)
    }

    mutating func stepLayout(by offset: Int) {
        seed = (seed - 1 + offset + 99_998) % 99_998 + 1
    }

    mutating func randomizeColors() {
        let source = Self.presets[Int.random(in: Self.presets.indices)].wallpaper
        let shift = Double.random(in: 0..<1)
        colors = source.colors.shuffled().map { color in
            var hsl = color.hsl
            hsl.hue += shift
            hsl.lightness = min(0.94, max(0.06, hsl.lightness + Double.random(in: -0.07...0.07)))
            return hsl.color
        }
    }

    mutating func randomizeParameters() {
        chaos = Double(Int.random(in: 32...74)) / 100
        grain = Double(Int.random(in: 32...62)) / 100
        grainSize = Double(Int.random(in: 4...12)) / 4
        grainDensity = Double(Int.random(in: 40...100)) / 100
        grainVariance = Double(Int.random(in: 0...80)) / 100
        grainLevelBlack = Double(Int.random(in: 0...25)) / 100
        grainLevelGamma = Double(Int.random(in: 14...26)) * 0.05
        grainLevelWhite = Double(Int.random(in: 75...100)) / 100
        seed = Int.random(in: 1...99_998)
    }

    static func random() -> Wallpaper {
        var wallpaper = presets[Int.random(in: presets.indices)].wallpaper
        wallpaper.randomizeColors()
        wallpaper.randomizeParameters()
        return wallpaper
    }

    static func accent(_ color: PaletteColor) -> Wallpaper {
        let hue = color.hsl.hue
        let colors = [
            HSL(hue: hue + 0.35, saturation: 0.45, lightness: 0.17).color,
            color,
            HSL(hue: hue + 0.08, saturation: 0.72, lightness: 0.69).color,
            HSL(hue: hue - 0.11, saturation: 0.54, lightness: 0.84).color,
            HSL(hue: hue - 0.07, saturation: 0.58, lightness: 0.13).color
        ]
        return Wallpaper(colors: colors, chaos: 0.52, grain: 0.46, seed: 351)
    }

    /// Авто-палитра из двух точек цветового колеса: точки задают два тона
    /// (угол — оттенок, радиус — насыщенность), а пять цветов собираются
    /// вокруг них со сдвигом оттенка и разной светлотой, поэтому палитра
    /// получается разнообразной, а не из двух исходных цветов.
    static func autoPalette(hue1: Double, saturation1: Double,
                            hue2: Double, saturation2: Double,
                            lightness1: Double = 0.54, lightness2: Double = 0.5) -> [PaletteColor] {
        let delta = hue2 - hue1 - (hue2 - hue1).rounded()
        let middle = (lightness1 + lightness2) / 2
        return [
            HSL(hue: hue1 - 0.06, saturation: saturation1 * 0.82, lightness: lightness1 * 0.32).color,
            HSL(hue: hue1, saturation: saturation1, lightness: lightness1).color,
            HSL(hue: hue1 + delta / 2, saturation: (saturation1 + saturation2) * 0.42,
                lightness: middle + 0.8 * middle * (1 - middle)).color,
            HSL(hue: hue2, saturation: saturation2, lightness: lightness2).color,
            HSL(hue: hue2 + 0.07, saturation: saturation2 * 0.76, lightness: lightness2 * 0.48).color
        ]
    }

    mutating func importPalette(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URLComponents(string: text.contains("://") ? text : "https://\(text)")
        let query = url?.queryItems ?? []
        let colorsParameter = query.first { $0.name.lowercased() == "colors" }?.value
        let source: String
        if let colorsParameter {
            source = colorsParameter
        } else if let host = url?.host?.lowercased(), host == "coolors.co" || host == "www.coolors.co" {
            source = url?.path.split(separator: "/").last.map(String.init) ?? ""
        } else {
            source = text
        }
        let tokens = source.split { $0.isWhitespace || ",;-".contains($0) }
        let palette = tokens.compactMap { PaletteColor(hex: String($0)) }
        guard tokens.count == palette.count, Wallpaper.colorRange.contains(palette.count) else { return false }

        colors = palette
        for item in query {
            guard let value = item.value.flatMap(Double.init), value.isFinite else { continue }
            let normalized = (min(1, max(0, value)) * 100).rounded() / 100
            switch item.name.lowercased() {
            case "chaos": chaos = normalized
            case "grain": grain = normalized
            default: break
            }
        }
        return true
    }
}

struct Favorite: Codable, Identifiable {
    var id = UUID()
    let name: String
    let wallpaper: Wallpaper

    var participates: Bool?

    static func next(in list: [Favorite], after current: Wallpaper, random: Bool) -> Wallpaper? {
        guard let first = list.first else { return nil }
        if random {
            return list.filter { $0.wallpaper != current }.randomElement()?.wallpaper ?? first.wallpaper
        }
        let index = list.firstIndex { $0.wallpaper == current } ?? -1
        return (1...list.count).lazy.map { list[(index + $0) % list.count].wallpaper }
            .first { $0 != current } ?? first.wallpaper
    }
}

struct PixelSize: Equatable, Sendable {
    var width: Int
    var height: Int

    var aspect: Double { Double(width) / Double(height) }

    func preview(maxEdge: Int) -> PixelSize {
        let scale = min(1, Double(maxEdge) / Double(max(width, height)))
        return PixelSize(width: max(1, Int((Double(width) * scale).rounded())),
                         height: max(1, Int((Double(height) * scale).rounded())))
    }
}

extension PixelSize: Codable {}
