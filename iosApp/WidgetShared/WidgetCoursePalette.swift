import CryptoKit
import SwiftUI

enum WidgetCoursePalette {
    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        init(_ hex: UInt32) {
            red = Double((hex >> 16) & 0xFF) / 255
            green = Double((hex >> 8) & 0xFF) / 255
            blue = Double(hex & 0xFF) / 255
        }

        var color: Color { Color(red: red, green: green, blue: blue) }

        private var luminance: Double {
            func linear(_ channel: Double) -> Double {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        func contrast(with other: Self) -> Double {
            let first = luminance
            let second = other.luminance
            return (max(first, second) + 0.05) / (min(first, second) + 0.05)
        }
    }

    struct Tile: Equatable {
        let fill: RGB
        let text: RGB
    }

    // UPCPocket Android 7b8fe97, timetable widget day/night resources (AGPL-3.0).
    private static let light: [UInt32] = [
        0x8DD3C7, 0xFFFFB3, 0xBEBADA, 0xFB8072, 0x80B1D3,
        0xFDB462, 0xB3DE69, 0xFCCDE5, 0xE6AB02, 0xBC80BD,
        0xCCEBC5, 0xFFED6F, 0xC40063, 0xD01010, 0x9D7660,
        0xFF7F00, 0x6A3D9A, 0x386CB0, 0x33A02C, 0x1B9E77
    ]
    private static let dark: [UInt32] = [
        0x285E55, 0x68673B, 0x544C71, 0x873D35, 0x315779,
        0x81542F, 0x4E642C, 0x784A65, 0x735512, 0x6E3E70,
        0x466447, 0x6B601A, 0x80204C, 0x832A2A, 0x725246,
        0x83480E, 0x573982, 0x2B477D, 0x2F642B, 0x185E48
    ]
    static let count = light.count

    // Keep each appearance preference a distinct ordering of all twenty colors.
    private static let ocean = [4, 0, 17, 19, 2, 16, 18, 10, 6, 9, 7, 14, 1, 11, 8, 5, 15, 3, 13, 12]
    private static let warm = [15, 7, 13, 9, 14, 11, 16, 0, 5, 12, 3, 8, 1, 2, 4, 17, 6, 10, 18, 19]

    static func paletteIndex(for name: String) -> Int {
        let identity = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let hash = SHA256.hash(data: Data(identity.utf8)).prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return wrapped(Int(Int32(bitPattern: hash)))
    }

    static func tile(for index: Int, paletteRawValue: String, dark usesDarkColors: Bool) -> Tile {
        let index = wrapped(index)
        let slot = switch paletteRawValue {
        case "ocean": ocean[index]
        case "warm": warm[index]
        default: index
        }
        let fill = RGB((usesDarkColors ? dark : light)[slot])
        let ink = RGB(0x111318)
        let paper = RGB(0xF7F7FA)
        let text = fill.contrast(with: ink) >= fill.contrast(with: paper) ? ink : paper
        if fill.contrast(with: text) >= 4.5 { return Tile(fill: fill, text: text) }
        let black = RGB(0)
        let white = RGB(0xFFFFFF)
        return Tile(fill: fill, text: fill.contrast(with: black) >= fill.contrast(with: white) ? black : white)
    }

    private static func wrapped(_ index: Int) -> Int {
        (index % count + count) % count
    }
}
