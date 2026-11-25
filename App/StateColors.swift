import AppKit
import SwiftUI

/// The state colours, the same on every page as in the Machine Room: violet for a request being answered,
/// blue for data and a model loading, green for healthy, amber for a warning, red for something serious and
/// grey for what isn't running. Every page of the window is dark like the Machine Room (`roomPage()`), so they are
/// drawn as `RoomPalette` has them; the deeper light shades are only for anything shown in a light appearance.
/// Pink, indigo and the paler ones stand for no state: they tell chart lines apart.
enum Tone {
    static let violet = pair(RoomPalette.violet, "#6B46E5")
    static let blue = pair(RoomPalette.blue, "#0A76C4")
    static let green = pair(RoomPalette.green, "#0A8560")
    static let amber = pair(RoomPalette.amber, "#A86200")
    static let red = pair(RoomPalette.red, "#D92D4F")
    static let grey = pair(RoomPalette.grey, "#5E6B84")

    static let pink = pair("#F07FD2", "#BE2E96")
    /// A prefill helper on another machine (oMLX's Prefill Accelerator) and what it sends; nothing else is lime.
    static let lime = pair(RoomPalette.lime, "#5E7A00")
    static let indigo = pair("#7B93FF", "#4660D6")
    /// MCP tools and what their answers carry, as on the Machine Room's workshops.
    static let teal = pair(RoomPalette.teal, "#0E8597")
    static let sky = pair("#A6DBFF", "#4D9FD6")
    static let lilac = pair("#C9B8FF", "#9A83EE")
    static let rose = pair("#F7BCE6", "#D873C0")
    static let slate = pair(RoomPalette.muted, "#6F7B93")
    /// A quieter blue, for what was already there: the cached part of a prompt, a model loading.
    static let blueSoft = pair("#2F668C", "#9CC8EA")
    /// Words on a pill filled with one of the colours above.
    static let onTone = pair(RoomPalette.background, "#FFFFFF")

    /// Chart lines that stand for no state, in the order they are handed out. Green, amber and red are kept
    /// for what they mean, so a line is never one of them.
    static let series: [Color] = [blue, violet, pink, sky, rose, lilac, indigo, slate]

    static func pair(_ dark: String, _ light: String) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            ink(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }

    private static func ink(_ hex: String) -> NSColor {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
