import AvenCore
import Foundation
import XCTest

final class AppIconDesignTests: XCTestCase {
    func testMonochromeTracksBackgroundInBothDirectionsAndTintStaysFixed() {
        var icon = AppIconDesign(.cobalt)
        icon.setBackground(.preset(.midnight))
        XCTAssertNil(icon.tint, "Preserve the original white Fold palette on dark tiles")
        icon.setBackground(.preset(.ivory))
        XCTAssertEqual(icon.ink, 0)
        icon.setBackground(.preset(.midnight))
        XCTAssertEqual(icon.ink, 0xFFFFFF)
        icon.setBackground(.solid(0xFFFFFF))
        XCTAssertEqual(icon.ink, 0)
        icon.setBackground(.solid(0))
        XCTAssertEqual(icon.ink, 0xFFFFFF)
        icon.tint = 0xC03452
        icon.setBackground(.preset(.ivory))
        XCTAssertEqual(icon.ink, 0xC03452)
        icon.setBackground(.gradient(SpaceGradient(), brightness: 0.12))
        XCTAssertEqual(icon.ink, 0xC03452)
    }

    func testGradientUsesThemeWheelAndBrightnessForContrast() {
        var icon = AppIconDesign(.ivory)
        icon.tint = 0
        var wheel = SpaceGradient(hue: 0)
        wheel.moveColor(at: 0, saturation: 1)
        icon.setBackground(.gradient(wheel, brightness: 1))
        XCTAssertEqual(icon.background.colors, [0xFF0000, 0x00FFFF])
        wheel.hasThirdColor = true
        icon.setBackground(.gradient(wheel, brightness: 1))
        XCTAssertEqual(icon.ink, 0xFFFFFF, "The blue overlay darkens the red-green base under the ribbon")
        icon.setBackground(.gradient(wheel, brightness: 0.1))
        XCTAssertEqual(icon.background.colors.count, 3)
        XCTAssertEqual(icon.ink, 0xFFFFFF)
        wheel.moveColor(at: 0, saturation: 0)
        icon.setBackground(.gradient(wheel, brightness: 1))
        XCTAssertEqual(icon.ink, 0)
        let previous = icon
        icon.setBackground(.gradient(wheel, brightness: .nan))
        icon.setBackground(.solid(0x1000000))
        XCTAssertEqual(icon, previous)
    }

    func testBlackSwatchBrightensToGrayAndDimmingAColorKeepsItsHue() {
        var design = AppIconDesign(.ivory)
        var neutral = AppIconDesign.Palette(rgb: 0)
        neutral.brightness = 0.5
        design.apply(neutral, to: .tint)
        XCTAssertEqual(design.ink, 0x808080)
        let green = AppIconDesign.Palette(rgb: 0x00FF00)
        var dark = AppIconDesign.Palette(rgb: 0, previous: green.wheel)
        dark.brightness = 1
        design.apply(dark, to: .tint)
        XCTAssertEqual(design.ink, 0x00FF00)
    }

    func testHexAndWheelShareColorsAndPreserveTheOtherLayer() {
        XCTAssertEqual(AppIconDesign.parseHex(" #eE149F "), 0xEE149F)
        for invalid in ["", "fff", "#FF00", "+00000", "FF0000FF", "##000000", "xyzxyz"] {
            XCTAssertNil(AppIconDesign.parseHex(invalid))
        }
        var design = AppIconDesign(.midnight)
        for color: UInt32 in [0, 0xFFFFFF, 0xEE149F, 0x36DC7A, 0x777777, 0xFCA302, 0x090DFF] {
            design.apply(.init(rgb: color), to: .tint)
            XCTAssertEqual(design.ink, color)
            XCTAssertEqual(design.background, .preset(.midnight))
        }
        var palette = AppIconDesign.Palette(rgb: 0xFFFFFF)
        palette.setCount(3)
        design.apply(palette, to: .background)
        XCTAssertEqual(Set(design.background.colors).count, 3)
        let primary = design.background.colors[0]
        palette.setCount(2)
        design.apply(palette, to: .background)
        XCTAssertEqual(design.background.colors.count, 2)
        palette.setCount(1)
        design.apply(palette, to: .background)
        XCTAssertEqual(design.background, .solid(primary))
        XCTAssertEqual(design.ink, 0x090DFF)
    }

    func testRecipeSurvivesPreferencesAndPresetReplacesIt() throws {
        var workspace = Workspace()
        for preset in AppIconPreset.allCases {
            for style in AppIconDesign.Style.allCases {
                var icon = AppIconDesign(preset)
                icon.style = style
                icon.setBackground(.gradient(SpaceGradient(hasThirdColor: true), brightness: 0.8))
                XCTAssertNotNil(
                    workspace.updateBrowserPreferences {
                        $0.icon = preset.rawValue
                        $0.customIcon = icon
                    })
                let data = try JSONEncoder().encode(workspace.preferences)
                var restored = try JSONDecoder().decode(BrowserPreferences.self, from: data)
                XCTAssertEqual(restored.customIcon, icon)
                restored.icon = "ivory"
                XCTAssertNil(restored.customIcon)
                XCTAssertEqual(restored.savedIcon, icon)
            }
        }
        var bad = AppIconDesign(.ivory)
        bad.tint = .max
        XCTAssertNil(workspace.updateBrowserPreferences { $0.customIcon = bad })
        let data = Data(
            #"{"icon":"ember","savedIcon":{"style":"missing"},"usesCustomIcon":true,"showFullURL":true}"#.utf8)
        let restored = try JSONDecoder().decode(BrowserPreferences.self, from: data)
        XCTAssertNil(restored.customIcon)
        XCTAssertTrue(restored.showFullURL)
        XCTAssertEqual(restored.icon, "ember")
    }
}
