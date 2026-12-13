import XCTest
@testable import Codeg

/// Space colors (``SpaceColors``) against codeg's `src/lib/space-colors.ts`:
/// the stored text is read the same way, and every tint token comes out as
/// the same CSS the desktop writes, so a space shows the same colors on the
/// phone. The expected values were produced by running the desktop module.
final class SpaceColorTests: XCTestCase {
    /// `oklch(L C H[ / A])` as the desktop's `oklchCss` writes it.
    private func css(_ color: Oklch, alpha: Double? = nil) -> String {
        let body = "\(SpaceColors.number(color.l)) \(SpaceColors.number(color.c)) \(SpaceColors.number(color.h))"
        guard let alpha, alpha < 1 else { return "oklch(\(body))" }
        return "oklch(\(body) / \(SpaceColors.number(alpha)))"
    }

    private func tokens(_ t: SpaceTintTokens) -> [String: String] {
        [
            "frame": css(t.frame), "frame-accent": css(t.frameAccent), "frame-border": css(t.frameBorder),
            "primary": css(t.primary), "primary-foreground": css(t.primaryForeground), "ring": css(t.ring),
            "accent": css(t.accent), "activity": css(t.activity), "selection": css(t.selection, alpha: t.selectionAlpha),
        ]
    }

    /// What the desktop module gives for these colors (its parse, swatch and
    /// both modes' tints).
    private static let desktop = #"""
{
    "blue": {"spec": "oklch(0.58 0.19 260)", "intensity": "medium", "l": 0.58, "c": 0.19, "h": 260, "swatch": "#2d74e8", "light": {"frame": "oklch(0.913 0.042 260)", "frame-accent": "oklch(0.868 0.053 260)", "frame-border": "oklch(0.853 0.046 260)", "primary": "oklch(0.58 0.19 260)", "primary-foreground": "oklch(0.985 0.007 260)", "ring": "oklch(0.58 0.19 260)", "accent": "oklch(0.955 0.021 260)", "activity": "oklch(0.5 0.19 260)", "selection": "oklch(0.72 0.146 260 / 0.4)"}, "dark": {"frame": "oklch(0.24 0.042 260)", "frame-accent": "oklch(0.285 0.053 260)", "frame-border": "oklch(0.31 0.046 260)", "primary": "oklch(0.64 0.19 260)", "primary-foreground": "oklch(0.21 0.04 260)", "ring": "oklch(0.56 0.19 260)", "accent": "oklch(0.3 0.03 260)", "activity": "oklch(0.8 0.101 260)", "selection": "oklch(0.62 0.19 260 / 0.45)"}},
    "red": {"spec": "oklch(0.63 0.21 27)", "intensity": "medium", "l": 0.63, "c": 0.21, "h": 27, "swatch": "#ed413b", "light": {"frame": "oklch(0.918 0.042 27)", "frame-accent": "oklch(0.873 0.053 27)", "frame-border": "oklch(0.858 0.046 27)", "primary": "oklch(0.63 0.21 27)", "primary-foreground": "oklch(0.985 0.007 27)", "ring": "oklch(0.63 0.21 27)", "accent": "oklch(0.955 0.022 27)", "activity": "oklch(0.5 0.204 27)", "selection": "oklch(0.72 0.174 27 / 0.4)"}, "dark": {"frame": "oklch(0.24 0.042 27)", "frame-accent": "oklch(0.285 0.053 27)", "frame-border": "oklch(0.31 0.046 27)", "primary": "oklch(0.64 0.21 27)", "primary-foreground": "oklch(0.985 0.007 27)", "ring": "oklch(0.56 0.21 27)", "accent": "oklch(0.3 0.03 27)", "activity": "oklch(0.8 0.114 27)", "selection": "oklch(0.62 0.21 27 / 0.45)"}},
    "green": {"spec": "oklch(0.66 0.17 148)", "intensity": "medium", "l": 0.66, "c": 0.17, "h": 148, "swatch": "#30ad51", "light": {"frame": "oklch(0.948 0.042 148)", "frame-accent": "oklch(0.903 0.053 148)", "frame-border": "oklch(0.888 0.046 148)", "primary": "oklch(0.66 0.17 148)", "primary-foreground": "oklch(0.21 0.04 148)", "ring": "oklch(0.66 0.17 148)", "accent": "oklch(0.955 0.022 148)", "activity": "oklch(0.5 0.145 148)", "selection": "oklch(0.72 0.17 148 / 0.4)"}, "dark": {"frame": "oklch(0.24 0.042 148)", "frame-accent": "oklch(0.285 0.053 148)", "frame-border": "oklch(0.31 0.046 148)", "primary": "oklch(0.66 0.17 148)", "primary-foreground": "oklch(0.21 0.04 148)", "ring": "oklch(0.58 0.168 148)", "accent": "oklch(0.3 0.03 148)", "activity": "oklch(0.8 0.17 148)", "selection": "oklch(0.62 0.17 148 / 0.45)"}},
    "oklch(0.58 0.21 296)": {"spec": "oklch(0.58 0.21 296)", "intensity": "medium", "l": 0.58, "c": 0.21, "h": 296, "swatch": "#8954e5", "light": {"frame": "oklch(0.923 0.042 296)", "frame-accent": "oklch(0.878 0.052 296)", "frame-border": "oklch(0.863 0.046 296)", "primary": "oklch(0.58 0.21 296)", "primary-foreground": "oklch(0.985 0.008 296)", "ring": "oklch(0.58 0.21 296)", "accent": "oklch(0.955 0.022 296)", "activity": "oklch(0.5 0.21 296)", "selection": "oklch(0.72 0.165 296 / 0.4)"}, "dark": {"frame": "oklch(0.24 0.042 296)", "frame-accent": "oklch(0.285 0.053 296)", "frame-border": "oklch(0.31 0.046 296)", "primary": "oklch(0.64 0.21 296)", "primary-foreground": "oklch(0.985 0.008 296)", "ring": "oklch(0.56 0.21 296)", "accent": "oklch(0.3 0.03 296)", "activity": "oklch(0.8 0.114 296)", "selection": "oklch(0.62 0.21 296 / 0.45)"}},
    "oklch(0.69 0.18 355);vivid": {"spec": "oklch(0.69 0.18 355)", "intensity": "vivid", "l": 0.69, "c": 0.18, "h": 355, "swatch": "#ed64a1", "light": {"frame": "oklch(0.883 0.07 355)", "frame-accent": "oklch(0.838 0.087 355)", "frame-border": "oklch(0.823 0.077 355)", "primary": "oklch(0.69 0.18 355)", "primary-foreground": "oklch(0.21 0.04 355)", "ring": "oklch(0.69 0.18 355)", "accent": "oklch(0.955 0.022 355)", "activity": "oklch(0.5 0.18 355)", "selection": "oklch(0.72 0.18 355 / 0.4)"}, "dark": {"frame": "oklch(0.275 0.07 355)", "frame-accent": "oklch(0.32 0.088 355)", "frame-border": "oklch(0.345 0.077 355)", "primary": "oklch(0.69 0.18 355)", "primary-foreground": "oklch(0.21 0.04 355)", "ring": "oklch(0.61 0.18 355)", "accent": "oklch(0.3 0.03 355)", "activity": "oklch(0.8 0.13 355)", "selection": "oklch(0.62 0.18 355 / 0.45)"}},
    "#3B82F6": {"spec": "#3b82f6", "intensity": "medium", "l": 0.6230830295087604, "c": 0.18801471201981484, "h": 259.8145266738871, "swatch": "#3b82f6", "light": {"frame": "oklch(0.913 0.042 259.8)", "frame-accent": "oklch(0.868 0.053 259.8)", "frame-border": "oklch(0.853 0.046 259.8)", "primary": "oklch(0.623 0.188 259.8)", "primary-foreground": "oklch(0.985 0.007 259.8)", "ring": "oklch(0.623 0.188 259.8)", "accent": "oklch(0.955 0.021 259.8)", "activity": "oklch(0.5 0.188 259.8)", "selection": "oklch(0.72 0.146 259.8 / 0.4)"}, "dark": {"frame": "oklch(0.24 0.042 259.8)", "frame-accent": "oklch(0.285 0.053 259.8)", "frame-border": "oklch(0.31 0.046 259.8)", "primary": "oklch(0.64 0.188 259.8)", "primary-foreground": "oklch(0.21 0.04 259.8)", "ring": "oklch(0.56 0.188 259.8)", "accent": "oklch(0.3 0.03 259.8)", "activity": "oklch(0.8 0.101 259.8)", "selection": "oklch(0.62 0.188 259.8 / 0.45)"}},
    "#f80;vivid": {"spec": "#f80", "intensity": "vivid", "l": 0.7442024678682804, "c": 0.1811708103259855, "h": 56.458460261770725, "swatch": "#ff8800", "light": {"frame": "oklch(0.883 0.074 56.5)", "frame-accent": "oklch(0.838 0.092 56.5)", "frame-border": "oklch(0.823 0.081 56.5)", "primary": "oklch(0.7 0.17 56.5)", "primary-foreground": "oklch(0.21 0.04 56.5)", "ring": "oklch(0.7 0.17 56.5)", "accent": "oklch(0.955 0.022 56.5)", "activity": "oklch(0.5 0.122 56.5)", "selection": "oklch(0.72 0.175 56.5 / 0.4)"}, "dark": {"frame": "oklch(0.28 0.069 56.5)", "frame-accent": "oklch(0.325 0.079 56.5)", "frame-border": "oklch(0.35 0.075 56.5)", "primary": "oklch(0.744 0.181 56.5)", "primary-foreground": "oklch(0.21 0.04 56.5)", "ring": "oklch(0.664 0.162 56.5)", "accent": "oklch(0.3 0.03 56.5)", "activity": "oklch(0.8 0.135 56.5)", "selection": "oklch(0.62 0.151 56.5 / 0.45)"}},
    "oklch(62% 0.2 30) ; subtle": {"spec": "oklch(62% 0.2 30)", "intensity": "subtle", "l": 0.62, "c": 0.2, "h": 30, "swatch": "#e54533", "light": {"frame": "oklch(0.957 0.021 30)", "frame-accent": "oklch(0.912 0.027 30)", "frame-border": "oklch(0.897 0.024 30)", "primary": "oklch(0.62 0.2 30)", "primary-foreground": "oklch(0.985 0.007 30)", "ring": "oklch(0.62 0.2 30)", "accent": "oklch(0.955 0.022 30)", "activity": "oklch(0.5 0.2 30)", "selection": "oklch(0.72 0.175 30 / 0.4)"}, "dark": {"frame": "oklch(0.215 0.022 30)", "frame-accent": "oklch(0.26 0.027 30)", "frame-border": "oklch(0.285 0.024 30)", "primary": "oklch(0.64 0.2 30)", "primary-foreground": "oklch(0.985 0.007 30)", "ring": "oklch(0.56 0.2 30)", "accent": "oklch(0.3 0.03 30)", "activity": "oklch(0.8 0.115 30)", "selection": "oklch(0.62 0.2 30 / 0.45)"}},
    "graphite": {"spec": "oklch(0.45 0 0)", "intensity": "medium", "l": 0.45, "c": 0, "h": 0, "swatch": "#555555", "light": {"frame": "oklch(0.948 0 0)", "frame-accent": "oklch(0.903 0 0)", "frame-border": "oklch(0.888 0 0)", "primary": "oklch(0.46 0 0)", "primary-foreground": "oklch(0.985 0 0)", "ring": "oklch(0.46 0 0)", "accent": "oklch(0.955 0 0)", "activity": "oklch(0.5 0 0)", "selection": "oklch(0.72 0.02 0 / 0.4)"}, "dark": {"frame": "oklch(0.24 0 0)", "frame-accent": "oklch(0.285 0 0)", "frame-border": "oklch(0.31 0 0)", "primary": "oklch(0.64 0 0)", "primary-foreground": "oklch(0.21 0 0)", "ring": "oklch(0.56 0 0)", "accent": "oklch(0.3 0 0)", "activity": "oklch(0.8 0 0)", "selection": "oklch(0.62 0.02 0 / 0.45)"}},
    "rose;subtle": {"spec": "oklch(0.69 0.18 355)", "intensity": "subtle", "l": 0.69, "c": 0.18, "h": 355, "swatch": "#ed64a1", "light": {"frame": "oklch(0.962 0.021 355)", "frame-accent": "oklch(0.917 0.026 355)", "frame-border": "oklch(0.902 0.023 355)", "primary": "oklch(0.69 0.18 355)", "primary-foreground": "oklch(0.21 0.04 355)", "ring": "oklch(0.69 0.18 355)", "accent": "oklch(0.955 0.022 355)", "activity": "oklch(0.5 0.18 355)", "selection": "oklch(0.72 0.18 355 / 0.4)"}, "dark": {"frame": "oklch(0.215 0.022 355)", "frame-accent": "oklch(0.26 0.027 355)", "frame-border": "oklch(0.285 0.024 355)", "primary": "oklch(0.69 0.18 355)", "primary-foreground": "oklch(0.21 0.04 355)", "ring": "oklch(0.61 0.18 355)", "accent": "oklch(0.3 0.03 355)", "activity": "oklch(0.8 0.13 355)", "selection": "oklch(0.62 0.18 355 / 0.45)"}}
}
"""#

    func testEveryTokenMatchesTheDesktop() throws {
        let expected = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(Self.desktop.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(expected.count, 10)
        for (text, want) in expected {
            let color = try XCTUnwrap(SpaceColors.parse(text), text)
            XCTAssertEqual(color.spec, want["spec"] as? String, text)
            XCTAssertEqual(color.intensity.rawValue, want["intensity"] as? String, text)
            XCTAssertEqual(color.l, try XCTUnwrap(want["l"] as? Double), accuracy: 1e-9, text)
            XCTAssertEqual(color.c, try XCTUnwrap(want["c"] as? Double), accuracy: 1e-9, text)
            XCTAssertEqual(color.h, try XCTUnwrap(want["h"] as? Double), accuracy: 1e-9, text)
            XCTAssertEqual(SpaceColors.swatchHex(text), want["swatch"] as? String, text)
            let tint = SpaceColors.tint(color)
            XCTAssertEqual(tokens(tint.light), want["light"] as? [String: String], "\(text) light")
            XCTAssertEqual(tokens(tint.dark), want["dark"] as? [String: String], "\(text) dark")
        }
    }

    func testThePaletteIsTheDesktopsWithTheSameSwatches() {
        let expected: [(String, String, String)] = [
            ("red", "oklch(0.63 0.21 27)", "#ed413b"), ("orange", "oklch(0.7 0.18 50)", "#f37513"),
            ("amber", "oklch(0.78 0.16 74)", "#f3a51b"), ("yellow", "oklch(0.86 0.17 97)", "#f1d025"),
            ("lime", "oklch(0.8 0.19 128)", "#9ad335"), ("green", "oklch(0.66 0.17 148)", "#30ad51"),
            ("teal", "oklch(0.68 0.12 182)", "#0eb09e"), ("cyan", "oklch(0.73 0.12 212)", "#27bbd3"),
            ("sky", "oklch(0.7 0.14 238)", "#30a9eb"), ("blue", "oklch(0.58 0.19 260)", "#2d74e8"),
            ("indigo", "oklch(0.52 0.2 278)", "#5551d8"), ("violet", "oklch(0.58 0.21 296)", "#8954e5"),
            ("purple", "oklch(0.56 0.21 314)", "#9f40c8"), ("magenta", "oklch(0.62 0.23 332)", "#cf3dc2"),
            ("pink", "oklch(0.69 0.18 355)", "#ed64a1"), ("brown", "oklch(0.55 0.08 55)", "#966543"),
            ("slate", "oklch(0.55 0.035 255)", "#647386"), ("graphite", "oklch(0.45 0 0)", "#555555"),
        ]
        XCTAssertEqual(SpaceColors.palette.count, 18)
        for (entry, want) in zip(SpaceColors.palette, expected) {
            XCTAssertEqual(entry.id, want.0)
            XCTAssertEqual(SpaceColors.paletteSpec(entry), want.1)
            XCTAssertEqual(SpaceColors.hex(entry.oklch), want.2, entry.id)
        }
    }

    // MARK: - Stored text (the desktop's tests)

    func testReadsHexOklchAndPaletteTextWithAnOptionalIntensity() throws {
        XCTAssertEqual(SpaceColors.parse("#3B82F6")?.spec, "#3b82f6")
        XCTAssertEqual(SpaceColors.parse("#3B82F6")?.intensity, .medium)
        XCTAssertEqual(try XCTUnwrap(SpaceColors.parse("#3b82f6")).h, 259.8, accuracy: 0.05)
        XCTAssertEqual(SpaceColors.parse("#f80;vivid")?.spec, "#f80")
        XCTAssertEqual(SpaceColors.parse("#f80;vivid")?.intensity, .vivid)
        let percent = try XCTUnwrap(SpaceColors.parse("oklch(62% 0.2 30) ; subtle"))
        XCTAssertEqual(percent.l, 0.62, accuracy: 1e-12)
        XCTAssertEqual(percent.c, 0.2)
        XCTAssertEqual(percent.h, 30)
        XCTAssertEqual(percent.intensity, .subtle)
        XCTAssertEqual(SpaceColors.parse("oklch(0.5 0.1 400deg)")?.h, 40)
        XCTAssertEqual(SpaceColors.parse("#000000;loud")?.intensity, .medium)
        let trailing = try XCTUnwrap(SpaceColors.parse("oklch(0.5 0.1 30); background: red"))
        XCTAssertEqual(trailing.spec, "oklch(0.5 0.1 30)")
        XCTAssertEqual(trailing.intensity, .medium)
    }

    func testReadsNoColorFromNothingOrTextThatIsNone() {
        for text in [nil, "", "  ", ";vivid", "plaid", "#12345", "rgb(1,2,3)", "oklch(2 0.1 30)", "oklch(0.5 0.1)"] {
            XCTAssertNil(SpaceColors.parse(text), String(describing: text))
        }
    }

    func testMapsEveryPresetNameOfTheFirstReleaseOntoThePalette() {
        for preset in ["neutral", "zinc", "stone", "gray", "slate", "red", "rose", "orange", "green", "blue",
                       "yellow", "violet"] {
            XCTAssertNotNil(SpaceColors.paletteEntry(of: SpaceColors.parse(preset)), preset)
        }
        XCTAssertEqual(SpaceColors.paletteEntry(of: SpaceColors.parse("blue"))?.id, "blue")
        XCTAssertEqual(SpaceColors.paletteEntry(of: SpaceColors.parse("rose"))?.id, "pink")
        XCTAssertEqual(SpaceColors.paletteEntry(of: SpaceColors.parse("neutral"))?.id, "graphite")
        XCTAssertEqual(SpaceColors.parse("violet;vivid")?.intensity, .vivid)
    }

    func testWritesMediumAsTheBareColorAndTheOthersAfterASemicolon() {
        XCTAssertEqual(SpaceColors.format(spec: "#3b82f6"), "#3b82f6")
        XCTAssertEqual(SpaceColors.format(spec: "#3b82f6", intensity: .medium), "#3b82f6")
        XCTAssertEqual(SpaceColors.format(spec: "#3b82f6", intensity: .vivid), "#3b82f6;vivid")
        XCTAssertNil(SpaceColors.format(spec: nil, intensity: .vivid))
        XCTAssertNil(SpaceColors.format(spec: "  "))
        for entry in SpaceColors.palette {
            for intensity in SpaceIntensity.allCases {
                let text = SpaceColors.format(spec: SpaceColors.paletteSpec(entry), intensity: intensity)
                let back = SpaceColors.parse(text)
                XCTAssertEqual(back?.intensity, intensity)
                XCTAssertEqual(SpaceColors.paletteEntry(of: back)?.id, entry.id)
                XCTAssertLessThanOrEqual(text?.count ?? 0, SpaceColors.maxStoredLength)
            }
        }
    }

    func testACustomHueIsStoredAsTheDesktopsSliderStoresIt() {
        XCTAssertEqual(SpaceColors.customSpec(hue: 250), "oklch(0.64 0.18 250)")
        XCTAssertEqual(SpaceColors.customSpec(hue: 12.34), "oklch(0.64 0.18 12.3)")
        XCTAssertNil(SpaceColors.paletteEntry(of: SpaceColors.parse(SpaceColors.customSpec(hue: 250))))
    }

    // MARK: - Color math

    func testRoundTripsSRGBHexThroughOklch() throws {
        for hex in ["#3b82f6", "#ef4444", "#000000", "#ffffff", "#7f7f7f"] {
            XCTAssertEqual(SpaceColors.hex(try XCTUnwrap(SpaceColors.oklch(hex: hex))), hex)
        }
        XCTAssertNil(SpaceColors.oklch(hex: "zzz"))
    }

    func testBringsAnOutOfGamutColorInsideSRGBByChromaAlone() {
        let kept = SpaceColors.clampToSRGB(Oklch(l: 0.95, c: 0.3, h: 260))
        XCTAssertEqual(kept.l, 0.95)
        XCTAssertEqual(kept.h, 260)
        XCTAssertLessThan(kept.c, 0.05)
        XCTAssertGreaterThan(kept.c, 0)
    }

    func testMeasuresContrastLikeWCAG() {
        XCTAssertEqual(SpaceColors.contrastRatio(Oklch(l: 0, c: 0, h: 0), Oklch(l: 1, c: 0, h: 0)), 21, accuracy: 0.5)
    }

    // MARK: - The tint

    private var allColors: [String] {
        SpaceColors.palette.map(SpaceColors.paletteSpec) + ["#ffffff", "#000000", "#ffff00", "#0000ff"]
    }

    func testKeepsButtonTextReadableOnTheAccentInBothModes() throws {
        for text in allColors {
            for intensity in SpaceIntensity.allCases {
                var color = try XCTUnwrap(SpaceColors.parse(text))
                color.intensity = intensity
                let tint = SpaceColors.tint(color)
                for mode in [SpaceMode.light, .dark] {
                    let t = tint.tokens(mode)
                    XCTAssertGreaterThanOrEqual(SpaceColors.contrastRatio(t.primary, t.primaryForeground), 3.4,
                                                "\(text) \(mode)")
                }
            }
        }
    }

    func testColorsTheFrameMoreAsItGetsVividAndLeavesANeutralWithoutHue() throws {
        for mode in [SpaceMode.light, .dark] {
            for entry in SpaceColors.palette where entry.c >= 0.12 {
                let chroma = SpaceIntensity.allCases.map { intensity -> Double in
                    var color = SpaceColors.parse(SpaceColors.paletteSpec(entry))!
                    color.intensity = intensity
                    return SpaceColors.tintTokens(color, mode).frame.c
                }
                XCTAssertLessThan(chroma[0], chroma[1], entry.id)
                XCTAssertLessThan(chroma[1], chroma[2], entry.id)
            }
        }
        let graphite = try XCTUnwrap(SpaceColors.parse("graphite"))
        XCTAssertEqual(SpaceColors.tint(graphite).light.frame.c, 0)
        XCTAssertEqual(SpaceColors.tint(graphite).dark.frame.c, 0)
    }

    // MARK: - The phone's page

    func testThePagesBackdropIsTheDesktopFrameInLightModeAndStaysUnderTheCardsInDarkMode() throws {
        // The cards' own color in dark mode (Theme.bgElevated).
        let card = SpaceColors.oklch(linearR: SpaceColors.toLinear(0.078), g: SpaceColors.toLinear(0.085),
                                     b: SpaceColors.toLinear(0.098))
        for text in allColors {
            for intensity in SpaceIntensity.allCases {
                var color = try XCTUnwrap(SpaceColors.parse(text))
                color.intensity = intensity
                XCTAssertEqual(SpaceColors.pageBackdrop(color, .light), SpaceColors.tintTokens(color, .light).frame)
                let dark = SpaceColors.pageBackdrop(color, .dark)
                XCTAssertLessThan(dark.l, card.l, "\(text) \(intensity)")
                XCTAssertGreaterThanOrEqual(dark.c, 0)
                // Light text stays readable on it.
                XCTAssertGreaterThanOrEqual(SpaceColors.contrastRatio(dark, Oklch(l: 0.97, c: 0, h: 0)), 12)
            }
        }
        // More intensity, more color.
        let blue = try XCTUnwrap(SpaceColors.parse("blue"))
        let chroma = SpaceIntensity.allCases.map { intensity -> Double in
            var color = blue
            color.intensity = intensity
            return SpaceColors.pageBackdrop(color, .dark).c
        }
        XCTAssertLessThan(chroma[0], chroma[1])
        XCTAssertLessThan(chroma[1], chroma[2])
    }

    func testTheSwipeMixesTwoPagesThroughTheirColors() {
        let red = SpaceRGB(r: 1, g: 0, b: 0)
        let blue = SpaceRGB(r: 0, g: 0, b: 1)
        XCTAssertEqual(red.mixed(with: blue, 0), red)
        XCTAssertEqual(red.mixed(with: blue, 1), blue)
        let half = red.mixed(with: blue, 0.5)
        XCTAssertGreaterThan(half.r, 0.3)
        XCTAssertGreaterThan(half.b, 0.3)
        // Between red and blue lies purple, not grey: the mix keeps color
        // (OKLab's midpoint is about oklch(0.54 0.13 316)).
        let mixed = SpaceColors.oklch(linearR: SpaceColors.toLinear(half.r), g: SpaceColors.toLinear(half.g),
                                      b: SpaceColors.toLinear(half.b))
        XCTAssertGreaterThan(mixed.c, 0.1, "between red and blue lies purple, not grey")
        XCTAssertTrue((290...340).contains(mixed.h), "a purple hue, got \(mixed.h)")
    }
}
