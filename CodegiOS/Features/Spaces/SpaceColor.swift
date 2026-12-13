import Foundation

/// A space's color, and the window tint derived from it: a line-for-line
/// port of codeg's `src/lib/space-colors.ts`, so a space shows the same
/// colors on the phone as on the desktop.
///
/// Stored on the server as text (`space.color`): a hex color (`#3b82f6`), an
/// `oklch(L C H)` color, or (from the first release of spaces) a theme
/// preset name (`blue`), read as the palette color closest to it. An
/// intensity may follow after a semicolon (`#3b82f6;vivid`); without one it
/// is medium. Anything else reads as no color.
///
/// Every derived color is computed in OKLCH and brought inside sRGB by
/// lowering its chroma, so each hue keeps its lightness.
enum SpaceIntensity: String, CaseIterable, Codable, Sendable {
    case subtle, medium, vivid

    static let `default` = SpaceIntensity.medium
}

struct Oklch: Hashable, Sendable {
    /// Lightness, 0–1.
    var l: Double
    /// Chroma, 0 and up (about 0.37 at most inside sRGB).
    var c: Double
    /// Hue, degrees 0–360.
    var h: Double

    init(l: Double, c: Double, h: Double) {
        self.l = l
        self.c = c
        self.h = h
    }
}

/// A space's color as read from its stored text.
struct SpaceColor: Hashable, Sendable {
    var l: Double
    var c: Double
    var h: Double
    /// The color part as stored: `#rrggbb`, `oklch(…)` or a palette spec.
    var spec: String
    var intensity: SpaceIntensity

    var oklch: Oklch { Oklch(l: l, c: c, h: h) }
}

/// One color of the space editor's palette.
struct SpacePaletteEntry: Hashable, Identifiable, Sendable {
    /// Stable id: names the color in the UI and in tests.
    let id: String
    let l: Double
    let c: Double
    let h: Double

    var oklch: Oklch { Oklch(l: l, c: c, h: h) }
}

enum SpaceColors {
    /// The colors offered in the space editor: hues around the wheel at even
    /// steps, each at the lightness where it looks its best, plus brown and
    /// two neutrals. Stored as their `oklch(…)` text (``paletteSpec(_:)``).
    static let palette: [SpacePaletteEntry] = [
        .init(id: "red", l: 0.63, c: 0.21, h: 27),
        .init(id: "orange", l: 0.7, c: 0.18, h: 50),
        .init(id: "amber", l: 0.78, c: 0.16, h: 74),
        .init(id: "yellow", l: 0.86, c: 0.17, h: 97),
        .init(id: "lime", l: 0.8, c: 0.19, h: 128),
        .init(id: "green", l: 0.66, c: 0.17, h: 148),
        .init(id: "teal", l: 0.68, c: 0.12, h: 182),
        .init(id: "cyan", l: 0.73, c: 0.12, h: 212),
        .init(id: "sky", l: 0.7, c: 0.14, h: 238),
        .init(id: "blue", l: 0.58, c: 0.19, h: 260),
        .init(id: "indigo", l: 0.52, c: 0.2, h: 278),
        .init(id: "violet", l: 0.58, c: 0.21, h: 296),
        .init(id: "purple", l: 0.56, c: 0.21, h: 314),
        .init(id: "magenta", l: 0.62, c: 0.23, h: 332),
        .init(id: "pink", l: 0.69, c: 0.18, h: 355),
        .init(id: "brown", l: 0.55, c: 0.08, h: 55),
        .init(id: "slate", l: 0.55, c: 0.035, h: 255),
        .init(id: "graphite", l: 0.45, c: 0, h: 0),
    ]

    /// The theme preset names the first release of spaces stored, read as the
    /// palette color nearest each.
    static let legacyPresets: [String: String] = [
        "neutral": "graphite",
        "zinc": "graphite",
        "stone": "graphite",
        "gray": "slate",
        "slate": "slate",
        "red": "red",
        "rose": "pink",
        "orange": "orange",
        "green": "green",
        "blue": "blue",
        "yellow": "yellow",
        "violet": "violet",
    ]

    static let maxChroma = 0.37
    /// The most characters of color text the server keeps.
    static let maxStoredLength = 64

    // MARK: - Color math

    private static func toRad(_ deg: Double) -> Double { deg * .pi / 180 }

    /// Linear sRGB of an OKLCH color (may be outside 0–1: out of gamut).
    static func linearRGB(_ color: Oklch) -> (r: Double, g: Double, b: Double) {
        let a = color.c * cos(toRad(color.h))
        let b = color.c * sin(toRad(color.h))
        let l_ = color.l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = color.l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = color.l - 0.0894841775 * a - 1.291485548 * b
        let L = l_ * l_ * l_
        let M = m_ * m_ * m_
        let S = s_ * s_ * s_
        return (
            4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S,
            -1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S,
            -0.0041960863 * L - 0.7034186147 * M + 1.707614701 * S
        )
    }

    static func oklch(linearR r: Double, g: Double, b: Double) -> Oklch {
        let L = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let M = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let S = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let l = 0.2104542553 * L + 0.793617785 * M - 0.0040720468 * S
        let A = 1.9779984951 * L - 2.428592205 * M + 0.4505937099 * S
        let B = 0.0259040371 * L + 0.7827717662 * M - 0.808675766 * S
        let c = (A * A + B * B).squareRoot()
        var h = atan2(B, A) * 180 / .pi
        if h < 0 { h += 360 }
        return Oklch(l: l, c: c < 1e-4 ? 0 : c, h: c < 1e-4 ? 0 : h)
    }

    static func toLinear(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    static func toGamma(_ v: Double) -> Double {
        v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    private static func inGamut(_ rgb: (r: Double, g: Double, b: Double)) -> Bool {
        let e = 1e-4
        return rgb.r >= -e && rgb.r <= 1 + e && rgb.g >= -e && rgb.g <= 1 + e && rgb.b >= -e && rgb.b <= 1 + e
    }

    /// `color` with its chroma lowered until it is inside sRGB; lightness and
    /// hue kept.
    static func clampToSRGB(_ color: Oklch) -> Oklch {
        let l = min(1, max(0, color.l))
        let base = Oklch(l: l, c: max(0, color.c), h: color.h)
        if inGamut(linearRGB(base)) { return base }
        var lo = 0.0
        var hi = base.c
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if inGamut(linearRGB(Oklch(l: l, c: mid, h: base.h))) { lo = mid } else { hi = mid }
        }
        return Oklch(l: l, c: lo, h: base.h)
    }

    /// Gamma-encoded sRGB 0–1 of an OKLCH color (brought inside sRGB first).
    static func srgb(_ color: Oklch) -> (r: Double, g: Double, b: Double) {
        let rgb = linearRGB(clampToSRGB(color))
        func channel(_ v: Double) -> Double { min(1, max(0, toGamma(v))) }
        return (channel(rgb.r), channel(rgb.g), channel(rgb.b))
    }

    /// `#rrggbb` of an OKLCH color (brought inside sRGB first).
    static func hex(_ color: Oklch) -> String {
        let rgb = srgb(color)
        return "#" + [rgb.r, rgb.g, rgb.b].map { String(format: "%02x", Int((min(1, max(0, $0)) * 255).rounded())) }
            .joined()
    }

    /// OKLCH of a `#rgb` / `#rrggbb` color; nil when it is not one.
    static func oklch(hex text: String) -> Oklch? {
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 3 || digits.count == 6,
              digits.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        let chars = Array(digits)
        func channel(_ i: Int) -> Double {
            toLinear(Double(Int(String(chars[i * 2...i * 2 + 1]), radix: 16) ?? 0) / 255)
        }
        return oklch(linearR: channel(0), g: channel(1), b: channel(2))
    }

    /// WCAG relative luminance of an OKLCH color (inside sRGB).
    private static func luminance(_ color: Oklch) -> Double {
        let rgb = linearRGB(clampToSRGB(color))
        let r = min(1, max(0, rgb.r)), g = min(1, max(0, rgb.g)), b = min(1, max(0, rgb.b))
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// WCAG contrast ratio of two colors (1–21).
    static func contrastRatio(_ a: Oklch, _ b: Oklch) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func round(_ v: Double, _ digits: Int) -> Double {
        let f = pow(10, Double(digits))
        // JavaScript's Math.round: halves go up.
        return (v * f + 0.5).rounded(.down) / f
    }

    /// The color as CSS `oklch(…)` text holds it: inside sRGB, L and C to
    /// three places, H to one (zero for a neutral). What the desktop paints.
    static func cssRounded(_ color: Oklch) -> Oklch {
        let k = clampToSRGB(color)
        return Oklch(l: round(k.l, 3), c: round(k.c, 3), h: round(k.c == 0 ? 0 : k.h, 1))
    }

    // MARK: - Stored text

    private static let oklchPattern = try! NSRegularExpression(
        pattern: #"^oklch\(\s*([0-9]*\.?[0-9]+)(%?)\s+([0-9]*\.?[0-9]+)\s+([0-9]*\.?[0-9]+)(?:deg)?\s*\)$"#,
        options: [.caseInsensitive]
    )

    private static func parseOklch(_ text: String) -> Oklch? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = oklchPattern.firstMatch(in: trimmed, range: range) else { return nil }
        func group(_ i: Int) -> String {
            guard let r = Range(match.range(at: i), in: trimmed) else { return "" }
            return String(trimmed[r])
        }
        guard var l = Double(group(1)), let c = Double(group(3)), let rawH = Double(group(4)) else { return nil }
        if group(2) == "%" { l /= 100 }
        let h = rawH.truncatingRemainder(dividingBy: 360)
        guard l.isFinite, c.isFinite, h.isFinite, l <= 1 else { return nil }
        return Oklch(l: l, c: min(c, maxChroma), h: h)
    }

    /// The stored form of a palette color.
    static func paletteSpec(_ entry: SpacePaletteEntry) -> String {
        "oklch(\(number(entry.l)) \(number(entry.c)) \(number(entry.h)))"
    }

    /// A number as JavaScript writes it in a template string (`0.7`, `27`).
    static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        return String(value)
    }

    static func paletteEntry(id: String) -> SpacePaletteEntry? {
        palette.first { $0.id == id }
    }

    /// A space's stored color, read; nil for none (or text that is not one).
    static func parse(_ text: String?) -> SpaceColor? {
        guard let text else { return nil }
        let parts = text.components(separatedBy: ";")
        let spec = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spec.isEmpty else { return nil }
        let wanted = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""
        let intensity = SpaceIntensity(rawValue: wanted) ?? .default
        let lower = spec.lowercased()
        let named = legacyPresets[lower].flatMap(paletteEntry(id:)) ?? paletteEntry(id: lower)
        if let named {
            return SpaceColor(l: named.l, c: named.c, h: named.h, spec: paletteSpec(named), intensity: intensity)
        }
        let parsed = spec.hasPrefix("#") ? oklch(hex: spec) : parseOklch(spec)
        guard let parsed else { return nil }
        return SpaceColor(l: parsed.l, c: parsed.c, h: parsed.h, spec: lower, intensity: intensity)
    }

    /// The text a space's color is stored as. Medium, the default, is left out.
    static func format(spec: String?, intensity: SpaceIntensity = .default) -> String? {
        let trimmed = spec?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        return intensity == .default ? trimmed : "\(trimmed);\(intensity.rawValue)"
    }

    /// The palette entry a stored color is, if it is one.
    static func paletteEntry(of color: SpaceColor?) -> SpacePaletteEntry? {
        guard let color else { return nil }
        return palette.first { paletteSpec($0) == color.spec }
    }

    /// The color a space shows as on its dot: `#rrggbb`, or nil for none.
    static func swatchHex(_ text: String?) -> String? {
        parse(text).map { hex($0.oklch) }
    }

    /// Lightness and chroma a custom hue takes (the desktop's hue slider):
    /// about the palette's middle.
    static let customLightness = 0.64
    static let customChroma = 0.18

    /// The stored spec of a custom hue, as the desktop's slider writes it.
    static func customSpec(hue: Double) -> String {
        let rounded = (hue * 10).rounded() / 10
        return "oklch(\(number(customLightness)) \(number(customChroma)) \(number(rounded)))"
    }
}

// MARK: - The window tint

/// Light or dark appearance.
enum SpaceMode: Sendable {
    case light, dark
}

/// The tint a space's color gives a desktop window, per token, as the CSS
/// the desktop writes holds it (``SpaceColors/cssRounded(_:)``).
struct SpaceTintTokens: Hashable, Sendable {
    var frame: Oklch
    var frameAccent: Oklch
    var frameBorder: Oklch
    var primary: Oklch
    var primaryForeground: Oklch
    var ring: Oklch
    var accent: Oklch
    var activity: Oklch
    var selection: Oklch
    var selectionAlpha: Double
}

struct SpaceTint: Hashable, Sendable {
    var light: SpaceTintTokens
    var dark: SpaceTintTokens

    func tokens(_ mode: SpaceMode) -> SpaceTintTokens { mode == .dark ? dark : light }
}

extension SpaceColors {
    /// Per mode and intensity: the lightness and the most chroma of the
    /// window frame (sidebar, tab strip, status bar).
    static func frameTarget(_ mode: SpaceMode, _ intensity: SpaceIntensity) -> (l: Double, c: Double) {
        switch (mode, intensity) {
        case (.light, .subtle): return (0.967, 0.022)
        case (.light, .medium): return (0.948, 0.042)
        case (.light, .vivid): return (0.918, 0.075)
        case (.dark, .subtle): return (0.215, 0.022)
        case (.dark, .medium): return (0.24, 0.042)
        case (.dark, .vivid): return (0.275, 0.07)
        }
    }

    /// Text on a button of color `on`: near-white whenever it reads well
    /// enough, else near-black.
    private static func pickForeground(on: Oklch, h: Double, c: Double) -> Oklch {
        let light = Oklch(l: 0.985, c: min(c, 0.012), h: h)
        let dark = Oklch(l: 0.21, c: min(c, 0.04), h: h)
        let onLight = contrastRatio(on, light)
        if onLight >= 3.4 { return light }
        return onLight >= contrastRatio(on, dark) ? light : dark
    }

    /// The frame color: `target` chroma at `l`, or a slightly darker (light
    /// mode) or lighter (dark mode) shade that holds more of it, so every
    /// hue's frame looks about as colored as the others.
    static func frameColor(l: Double, target: Double, h: Double, mode: SpaceMode) -> Oklch {
        var best = clampToSRGB(Oklch(l: l, c: target, h: h))
        let step = mode == .dark ? 0.005 : -0.005
        var i = 1
        while i <= 7, best.c < target - 0.002 {
            let next = clampToSRGB(Oklch(l: l + step * Double(i), c: target, h: h))
            if next.c > best.c { best = next }
            i += 1
        }
        return best
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }

    /// How colorful a frame may get: full for a saturated color, nothing for
    /// a neutral one.
    static func share(_ color: SpaceColor) -> Double { clamp(color.c / 0.12, 0, 1) }

    static func tintTokens(_ color: SpaceColor, _ mode: SpaceMode) -> SpaceTintTokens {
        let h = color.h
        let share = share(color)
        let target = frameTarget(mode, color.intensity)
        let frame = frameColor(l: target.l, target: target.c * share, h: h, mode: mode)
        let frameC = frame.c
        let dark = mode == .dark
        let step: Double = dark ? 1 : -1
        let primary = clampToSRGB(Oklch(l: dark ? clamp(color.l, 0.64, 0.82) : clamp(color.l, 0.46, 0.7),
                                        c: color.c, h: h))
        let foreground = pickForeground(on: primary, h: h, c: color.c)
        let ring = dark ? Oklch(l: primary.l - 0.08, c: primary.c, h: h) : Oklch(l: primary.l, c: primary.c, h: h)
        let activity = Oklch(l: dark ? 0.8 : 0.5, c: color.c, h: h)
        return SpaceTintTokens(
            frame: cssRounded(frame),
            frameAccent: cssRounded(Oklch(l: frame.l + step * 0.045, c: frameC * 1.25, h: h)),
            frameBorder: cssRounded(Oklch(l: frame.l + step * (dark ? 0.07 : 0.06), c: frameC * 1.1, h: h)),
            primary: cssRounded(primary),
            primaryForeground: cssRounded(foreground),
            ring: cssRounded(ring),
            accent: cssRounded(Oklch(l: dark ? 0.3 : 0.955, c: (dark ? 0.03 : 0.022) * share, h: h)),
            activity: cssRounded(activity),
            selection: cssRounded(Oklch(l: dark ? 0.62 : 0.72, c: max(color.c, 0.02), h: h)),
            selectionAlpha: dark ? 0.45 : 0.4
        )
    }

    /// The window tint of a space's color, in both modes.
    static func tint(_ color: SpaceColor) -> SpaceTint {
        SpaceTint(light: tintTokens(color, .light), dark: tintTokens(color, .dark))
    }

    // MARK: The phone's page

    /// The phone page's backdrop lightness in dark mode, per intensity. The
    /// desktop's dark frame (0.215–0.275) is lighter than its content; the
    /// phone's page is the content's backdrop, with cards (about 0.20) above
    /// it, so it stays darker than the cards and keeps the frame's chroma.
    static func phoneDarkBackdropLightness(_ intensity: SpaceIntensity) -> Double {
        switch intensity {
        case .subtle: return 0.152
        case .medium: return 0.162
        case .vivid: return 0.178
        }
    }

    /// A space page's backdrop: the desktop frame in light mode; in dark
    /// mode the frame's chroma at ``phoneDarkBackdropLightness(_:)``.
    static func pageBackdrop(_ color: SpaceColor, _ mode: SpaceMode) -> Oklch {
        let target = frameTarget(mode, color.intensity)
        switch mode {
        case .light:
            return tintTokens(color, .light).frame
        case .dark:
            // At its own lightness (no walk toward a lighter shade that holds
            // more chroma), so it never comes up to the cards.
            return cssRounded(Oklch(l: phoneDarkBackdropLightness(color.intensity),
                                    c: target.c * share(color), h: color.h))
        }
    }
}
