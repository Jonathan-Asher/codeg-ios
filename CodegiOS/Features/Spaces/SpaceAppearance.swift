import SwiftUI

/// A gamma-encoded sRGB color, 0–1 per channel.
struct SpaceRGB: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ color: Oklch) {
        let rgb = SpaceColors.srgb(color)
        self.init(r: rgb.r, g: rgb.g, b: rgb.b)
    }

    init(_ resolved: Color.Resolved) {
        self.init(r: Double(resolved.red), g: Double(resolved.green), b: Double(resolved.blue))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    /// Mixed with `other` by `t` (0: this, 1: other) in OKLab, so the colors
    /// in between keep their lightness and don't go muddy.
    func mixed(with other: SpaceRGB, _ t: Double) -> SpaceRGB {
        if t <= 0 { return self }
        if t >= 1 { return other }
        let a = lab, b = other.lab
        let l = a.l + (b.l - a.l) * t
        let la = a.a + (b.a - a.a) * t
        let lb = a.b + (b.b - a.b) * t
        let c = (la * la + lb * lb).squareRoot()
        var h = atan2(lb, la) * 180 / .pi
        if h < 0 { h += 360 }
        return SpaceRGB(Oklch(l: l, c: c, h: h))
    }

    private var lab: (l: Double, a: Double, b: Double) {
        let k = SpaceColors.oklch(linearR: SpaceColors.toLinear(r), g: SpaceColors.toLinear(g),
                                  b: SpaceColors.toLinear(b))
        let rad = k.h * .pi / 180
        return (k.l, k.c * cos(rad), k.c * sin(rad))
    }
}

/// How a space page looks in one appearance: the backdrop the page sits
/// on (the desktop window's frame color), two soft glows of the space's
/// color for depth (as ``CodegBackground`` has the app accent's), and the
/// accent its buttons take. A page without a color looks like the rest of
/// the app.
struct SpaceLook: Equatable, Sendable {
    var backdrop: SpaceRGB
    var glow: SpaceRGB
    var glowOpacity: Double
    var secondGlow: SpaceRGB
    var secondGlowOpacity: Double
    /// Nil: the app's accent.
    var accent: SpaceRGB?
    /// Text on an accent fill.
    var onAccent: SpaceRGB?

    /// The glow behind ``CodegBackground``'s lower right.
    static let coolGlow = SpaceRGB(r: 0.30, g: 0.42, b: 0.95)

    /// The look of `color` (nil: the app's own, from its backdrop and accent).
    static func of(_ color: SpaceColor?, mode: SpaceMode, appBackdrop: SpaceRGB, appAccent: SpaceRGB) -> SpaceLook {
        let dark = mode == .dark
        guard let color else {
            return SpaceLook(backdrop: appBackdrop, glow: appAccent, glowOpacity: dark ? 0.16 : 0.10,
                             secondGlow: coolGlow, secondGlowOpacity: dark ? 0.14 : 0.07,
                             accent: nil, onAccent: nil)
        }
        let tokens = SpaceColors.tintTokens(color, mode)
        let strength: Double
        switch color.intensity {
        case .subtle: strength = 0.7
        case .medium: strength = 1
        case .vivid: strength = 1.45
        }
        let glow = SpaceRGB(tokens.primary)
        return SpaceLook(
            backdrop: SpaceRGB(SpaceColors.pageBackdrop(color, mode)),
            glow: glow,
            glowOpacity: (dark ? 0.20 : 0.15) * strength,
            secondGlow: glow,
            secondGlowOpacity: (dark ? 0.11 : 0.08) * strength,
            accent: glow,
            onAccent: SpaceRGB(tokens.primaryForeground)
        )
    }

    /// The look part way from this page to the next one, for the swipe.
    func mixed(with other: SpaceLook, _ t: Double) -> SpaceLook {
        if t <= 0 { return self }
        if t >= 1 { return other }
        return SpaceLook(
            backdrop: backdrop.mixed(with: other.backdrop, t),
            glow: glow.mixed(with: other.glow, t),
            glowOpacity: glowOpacity + (other.glowOpacity - glowOpacity) * t,
            secondGlow: secondGlow.mixed(with: other.secondGlow, t),
            secondGlowOpacity: secondGlowOpacity + (other.secondGlowOpacity - secondGlowOpacity) * t,
            accent: t < 0.5 ? accent : other.accent,
            onAccent: t < 0.5 ? onAccent : other.onAccent
        )
    }
}

/// The page backdrop: the look's color edge to edge, under the bars, with
/// its two glows. Radial gradients rather than blurred circles, so a swipe
/// that changes them every frame stays cheap.
struct SpaceBackdrop: View {
    let look: SpaceLook

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                look.backdrop.color
                RadialGradient(
                    stops: [
                        .init(color: look.glow.color.opacity(look.glowOpacity), location: 0),
                        .init(color: look.glow.color.opacity(look.glowOpacity * 0.55), location: 0.45),
                        .init(color: look.glow.color.opacity(0), location: 1),
                    ],
                    center: UnitPoint(x: 0.22, y: 0.2), startRadius: 0, endRadius: w * 0.95
                )
                RadialGradient(
                    stops: [
                        .init(color: look.secondGlow.color.opacity(look.secondGlowOpacity), location: 0),
                        .init(color: look.secondGlow.color.opacity(look.secondGlowOpacity * 0.5), location: 0.45),
                        .init(color: look.secondGlow.color.opacity(0), location: 1),
                    ],
                    center: UnitPoint(x: 0.86, y: 0.94), startRadius: 0, endRadius: w * 1.0
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A space's dot: its color, or a neutral ring for none.
struct SpaceSwatch: View {
    let colorText: String?
    var size: CGFloat = 10

    var body: some View {
        if let hex = SpaceColors.swatchHex(colorText), let color = Color(hexString: hex) {
            Circle().fill(color).frame(width: size, height: size)
        } else {
            Circle().strokeBorder(Theme.textTertiary, lineWidth: 1.5).frame(width: size, height: size)
        }
    }
}

/// A space's icon: its emoji, or its color's dot.
struct SpaceIcon: View {
    let space: SpaceInfo?
    var size: CGFloat = 18

    var body: some View {
        if let icon = space?.trimmedIcon {
            Text(verbatim: icon)
                .font(.system(size: size * 0.95))
                .frame(minWidth: size, minHeight: size)
        } else if let space {
            SpaceSwatch(colorText: space.color, size: size * 0.62)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "desktopcomputer")
                .font(.system(size: size * 0.75, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: size, height: size)
        }
    }
}

extension SpaceMode {
    init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .dark : .light
    }
}
