// Dewbar: hover the menu bar and it melts into a small live strip.
// One file, no dependencies. Built on your Mac by install.sh. MIT licensed.

import AppKit
import Combine
import CoreLocation
import CoreWLAN
import EventKit
import IOKit.ps
import ServiceManagement
import SwiftUI

let repoURL = "https://github.com/Bharathshiva24/dewbar"

// MARK: - Settings

/// Everything the Dewbar window can change. Kept in the app's own preferences.
enum Prefs {
    static let store = UserDefaults.standard

    static func isOn(_ mode: Mode) -> Bool { store.object(forKey: mode.key + ".on") as? Bool ?? true }
    static var halfWidth: CGFloat { CGFloat(store.object(forKey: "width") as? Double ?? 112) }
    static var textSpeed: CGFloat { CGFloat(store.object(forKey: "speed") as? Double ?? 30) }
    static var delay: Double { store.object(forKey: "delay") as? Double ?? 0 }
    static var weather: Bool { store.object(forKey: "weather") as? Bool ?? true }
    static var ownIcons: Bool { store.object(forKey: "ownIcons") as? Bool ?? false }

    static func glow(_ mode: Mode) -> [[CGFloat]] {
        let standard = mode.standardGlow
        return [parse(store.string(forKey: mode.key + ".left")) ?? standard[0],
                parse(store.string(forKey: mode.key + ".right")) ?? standard[1]]
    }

    static func parse(_ hex: String?) -> [CGFloat]? {
        guard let hex = hex, hex.count == 6, let n = Int(hex, radix: 16) else { return nil }
        return [CGFloat((n >> 16) & 255), CGFloat((n >> 8) & 255), CGFloat(n & 255)]
    }

    static func hex(_ c: [CGFloat]) -> String {
        c.map { String(format: "%02x", Int(max(0, min(255, $0.rounded())))) }.joined()
    }

    static func resetColors() {
        for mode in Mode.allCases {
            store.removeObject(forKey: mode.key + ".left")
            store.removeObject(forKey: mode.key + ".right")
        }
    }
}

// MARK: - Look

enum Look {
    static let deepest: CGFloat = 104
    static var halfFlat: CGFloat { Prefs.halfWidth }        // half the flat bottom edge
    static let shoulder: CGFloat = 72       // width of each S-curve
    static var halfText: CGFloat { Prefs.halfWidth - 6 }    // half the visible text area

    /// How far the strip hangs below the menu bar.
    static func depth(_ mode: Mode) -> CGFloat { mode == .clock ? deepest : 38 }
    static let base = rgb(11, 11, 12)
    static let green = rgb(76, 217, 114)

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
}

enum Mode: Int, CaseIterable {
    case wifi, battery, music, clock

    var key: String {
        switch self {
        case .wifi: return "wifi"
        case .battery: return "battery"
        case .music: return "music"
        case .clock: return "clock"
        }
    }

    /// Left and right glow, as red/green/blue 0-255.
    var glow: [[CGFloat]] { Prefs.glow(self) }

    var standardGlow: [[CGFloat]] {
        switch self {
        case .wifi: return [[36, 96, 230], [20, 150, 165]]
        case .battery: return [[214, 92, 20], [190, 130, 28]]
        case .music: return [[98, 54, 214], [30, 130, 58]]
        case .clock: return [[226, 104, 82], [54, 104, 214]]
        }
    }
}

// MARK: - Content

enum Piece {
    case strong(String)
    case soft(String)
    case icon(NSImage)
}

struct Track {
    var player: String          // bundle identifier
    var playing: Bool
    var title: String
    var artist: String
    var duration: Double
    var position: Double
    var artwork: String
    var readAt: Date

    var remaining: Double {
        let now = playing ? position + Date().timeIntervalSince(readAt) : position
        return max(0, duration - now)
    }
}

enum MusicState {
    case checking
    case nothing
    case denied
    case track(Track)
}

enum MusicCommand: String {
    case previous = "previous track"
    case toggle = "playpause"
    case next = "next track"
}

struct Spring {
    var value: CGFloat = 0
    var target: CGFloat = 0
    var speed: CGFloat = 0
    let stiffness: CGFloat
    let damping: CGFloat

    init(stiffness: CGFloat, damping: CGFloat) {
        self.stiffness = stiffness
        self.damping = damping
    }

    mutating func step(_ dt: CGFloat) {
        speed += ((target - value) * stiffness - speed * damping) * dt
        value += speed * dt
    }

    mutating func jump(to newValue: CGFloat) {
        value = newValue
        target = newValue
        speed = 0
    }
}

extension CGColor {
    func withA(_ a: CGFloat) -> CGColor { copy(alpha: a) ?? self }
}

// MARK: - The strip

final class StripView: NSView {
    struct Page: Equatable {
        var mode: Mode
        var index: Int
    }

    var barHeight: CGFloat = 24
    var darkBar = true
    var lines: [Mode: [Piece]] = [:]
    var music: MusicState = .checking
    var artwork: NSImage?
    var weather: Weather?
    var weatherNote = "Checking the weather\u{2026}"
    var nextEvent: NextEvent?
    var eventNote = "Checking your calendar\u{2026}"
    var pointerInside = false
    var onCommand: ((MusicCommand) -> Void)?

    private var center = Spring(stiffness: 260, damping: 28)
    private var depth = Spring(stiffness: 330, damping: 25)
    private var glow: [[CGFloat]] = Mode.wifi.glow
    private var page = Page(mode: .wifi, index: 0)
    private var wanted = Page(mode: .wifi, index: 0)
    private var fade: CGFloat = 0
    private var pageAge: CGFloat = 0
    private var modeAge: CGFloat = 0
    private var isOpen = false

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var isGone: Bool { !isOpen && depth.value < 0.4 }
    var openMode: Mode? { isOpen ? wanted.mode : nil }

    func show(_ mode: Mode, at x: CGFloat) {
        if isGone {
            center.jump(to: x)
            depth.jump(to: 0)
            glow = mode.glow
            page = Page(mode: mode, index: 0)
            wanted = page
            fade = 0
            pageAge = 0
            modeAge = 0
        } else if wanted.mode != mode {
            wanted = Page(mode: mode, index: 0)
            modeAge = 0
        }
        center.target = x
        isOpen = true
    }

    func hide() { isOpen = false }

    /// The part below the menu bar that reacts to the pointer (view coordinates).
    var bodyRect: NSRect {
        let half = Look.halfFlat + Look.shoulder * 0.45
        return NSRect(x: center.value - half, y: barHeight, width: half * 2, height: max(0, depth.value))
    }

    func step(_ dt: CGFloat, calm: Bool) {
        modeAge += dt
        if wanted.mode == .music { wanted.index = musicPage() }

        let switching = page.mode != wanted.mode
        depth.target = !isOpen ? 0 : (switching ? min(Look.depth(page.mode), Look.depth(wanted.mode)) * 0.5 : Look.depth(wanted.mode))
        if calm {
            depth.jump(to: depth.target)
            center.jump(to: center.target)
        } else {
            depth.step(dt)
            center.step(dt)
        }

        if page != wanted {
            fade -= dt / 0.11
            if fade <= 0 {
                fade = 0
                page = wanted
                pageAge = 0
            }
        } else {
            fade = min(1, fade + dt / 0.2)
            pageAge += dt
        }

        let ease = min(1, dt * 11)
        let goal = wanted.mode.glow
        for side in 0..<2 {
            for channel in 0..<3 {
                glow[side][channel] += (goal[side][channel] - glow[side][channel]) * ease
            }
        }
        needsDisplay = true
    }

    /// Music alternates between controls (0) and the song title (1).
    private func musicPage() -> Int {
        guard case .track = music, !pointerInside else { return 0 }
        return modeAge.truncatingRemainder(dividingBy: 8) < 3.4 ? 0 : 1
    }

    // MARK: Drawing

    private func outline() -> CGPath {
        let cx = center.value, y = barHeight, d = max(0, depth.value)
        let left = cx - Look.halfFlat - Look.shoulder
        let right = cx + Look.halfFlat + Look.shoulder
        let bend = Look.shoulder * 0.55
        let path = CGMutablePath()
        path.move(to: CGPoint(x: left, y: y))
        path.addCurve(to: CGPoint(x: left + Look.shoulder, y: y + d),
                      control1: CGPoint(x: left + bend, y: y),
                      control2: CGPoint(x: left + Look.shoulder - bend, y: y + d))
        path.addLine(to: CGPoint(x: right - Look.shoulder, y: y + d))
        path.addCurve(to: CGPoint(x: right, y: y),
                      control1: CGPoint(x: right - Look.shoulder + bend, y: y + d),
                      control2: CGPoint(x: right - bend, y: y))
        path.closeSubpath()
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, depth.value > 0.2 else { return }
        let cx = center.value, d = depth.value
        let solid = min(1, d / 16)
        let half = Look.halfFlat + Look.shoulder

        // The menu bar darkens behind the icons, fading out at both ends.
        // Skipped when the bar is light, because its icons are black.
        if darkBar {
            let wing = NSRect(x: cx - half - 20, y: 0, width: (half + 20) * 2, height: barHeight)
            ctx.saveGState()
            ctx.clip(to: wing)
            linear(ctx, [Look.base.withA(0), Look.base.withA(solid), Look.base.withA(solid), Look.base.withA(0)],
                   [0, 0.24, 0.76, 1],
                   from: CGPoint(x: wing.minX, y: 0), to: CGPoint(x: wing.maxX, y: 0))
            ctx.restoreGState()
        }

        // The hanging part.
        ctx.saveGState()
        ctx.addPath(outline())
        ctx.clip()
        let body = NSRect(x: cx - half, y: barHeight, width: half * 2, height: d)
        ctx.setFillColor(Look.base.withA(solid))
        ctx.fill(body)
        for side in 0..<2 {
            let c = glow[side]
            radial(ctx, Look.rgb(c[0], c[1], c[2], solid),
                   at: CGPoint(x: cx + (side == 0 ? -58 : 58), y: barHeight - 6), radius: 122)
        }
        linear(ctx, [Look.base.withA(0), Look.base.withA(0.86)], [0.2, 1],
               from: CGPoint(x: 0, y: barHeight), to: CGPoint(x: 0, y: barHeight + max(d, 1)))
        ctx.clip(to: NSRect(x: body.minX, y: barHeight, width: body.width, height: 1))
        linear(ctx, [lit(glow[0], 0), lit(glow[0], 0.85 * solid), lit(glow[1], 0.85 * solid), lit(glow[1], 0)],
               [0.1, 0.36, 0.64, 0.9],
               from: CGPoint(x: body.minX, y: 0), to: CGPoint(x: body.maxX, y: 0))
        ctx.restoreGState()

        let ready = min(1, max(0, (d / Look.depth(page.mode) - 0.55) / 0.4))
        let shown = fade * ready
        guard shown > 0.01 else { return }
        ctx.saveGState()
        ctx.addPath(outline())
        ctx.clip()
        ctx.setAlpha(shown)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        drawPage(ctx, middle: CGPoint(x: cx, y: barHeight + d / 2 - 0.5))
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func drawPage(_ ctx: CGContext, middle: CGPoint) {
        let textArea = NSRect(x: middle.x - Look.halfText, y: middle.y - 12, width: Look.halfText * 2, height: 24)
        if page.mode == .clock {
            drawDay(ctx, x: middle.x)
            return
        }
        guard page.mode == .music else {
            marquee(ctx, lines[page.mode] ?? [.soft("Checking\u{2026}")], in: textArea)
            return
        }
        switch music {
        case .checking:
            marquee(ctx, [.soft("Checking what\u{2019}s playing\u{2026}")], in: textArea)
        case .nothing:
            marquee(ctx, [.strong("Nothing playing"), .soft("Start a song or a video")], in: textArea)
        case .denied:
            marquee(ctx, [.strong("Needs permission"),
                          .soft("Allow Dewbar in System Settings \u{203A} Privacy & Security \u{203A} Automation")],
                    in: textArea)
        case .track(let track):
            let art = NSRect(x: textArea.minX, y: middle.y - 11, width: 22, height: 22)
            if let image = artwork {
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: art, cornerWidth: 4, cornerHeight: 4, transform: nil))
                ctx.clip()
                // Fill the square, cropping wide video thumbnails.
                let short = max(1, min(image.size.width, image.size.height))
                let wide = NSSize(width: art.width * image.size.width / short, height: art.height * image.size.height / short)
                let fill = NSRect(x: art.midX - wide.width / 2, y: art.midY - wide.height / 2, width: wide.width, height: wide.height)
                image.draw(in: fill, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                ctx.restoreGState()
            }
            if page.index == 1 {
                let area = NSRect(x: textArea.minX + 32, y: textArea.minY, width: textArea.width - 32, height: 24)
                marquee(ctx, [.strong(track.title), .soft("\u{2013}"), .soft(track.artist)], in: area)
            } else {
                drawControls(ctx, track, middle: middle)
            }
        }
    }

    /// Weather, this week, and the next event.
    private func drawDay(_ ctx: CGContext, x: CGFloat) {
        let left = x - Look.halfText, width = Look.halfText * 2, top = barHeight

        let first = NSRect(x: left, y: top + 8, width: width, height: 24)
        if let weather = weather {
            let range = text("\(weather.high)\u{00B0} / \(weather.low)\u{00B0}", strong: false)
            let rangeWidth = ceil(range.size().width)
            range.draw(at: NSPoint(x: first.maxX - rangeWidth, y: first.midY - range.size().height / 2))
            if let icon = symbol(weather.symbol) {
                let scale = min(20 / icon.size.width, 17 / icon.size.height)
                let size = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
                icon.draw(in: NSRect(x: left + 10 - size.width / 2, y: first.midY - size.height / 2, width: size.width, height: size.height),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let now = text("\(weather.now)\u{00B0}", strong: true)
            now.draw(at: NSPoint(x: left + 27, y: first.midY - now.size().height / 2))
            let start = left + 27 + ceil(now.size().width) + 6
            let label = text(weather.summary, strong: false)
            let room = NSRect(x: start, y: first.minY, width: first.maxX - rangeWidth - 8 - start, height: 24)
            ctx.saveGState()
            ctx.clip(to: room)
            label.draw(at: NSPoint(x: start, y: first.midY - label.size().height / 2))
            ctx.restoreGState()
        } else {
            marquee(ctx, [.soft(weatherNote)], in: first)
        }

        let calendar = Calendar.current
        let today = Date()
        if let week = calendar.dateInterval(of: .weekOfYear, for: today) {
            let letters = calendar.veryShortWeekdaySymbols
            for index in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: index, to: week.start) else { continue }
                let middle = left + (CGFloat(index) + 0.5) * width / 7
                let isToday = calendar.isDate(day, inSameDayAs: today)
                let letter = letters[(calendar.component(.weekday, from: day) - 1) % letters.count]
                centered(letter, at: CGPoint(x: middle, y: top + 42), size: 9, weight: .medium, color: NSColor(white: 1, alpha: 0.55))
                if isToday {
                    ctx.setFillColor(Look.rgb(255, 255, 255))
                    ctx.fillEllipse(in: CGRect(x: middle - 9.5, y: top + 48.5, width: 19, height: 19))
                }
                centered("\(calendar.component(.day, from: day))", at: CGPoint(x: middle, y: top + 58), size: 12,
                         weight: isToday ? .semibold : .regular, color: isToday ? .black : .white)
            }
        }

        let last = NSRect(x: left, y: top + 74, width: width, height: 24)
        if let event = nextEvent {
            marquee(ctx, [.strong(event.title), .soft(event.when)], in: last)
        } else {
            marquee(ctx, [.soft(eventNote)], in: last)
        }
    }

    private func centered(_ string: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let label = NSAttributedString(string: string, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color,
        ])
        let box = label.size()
        label.draw(at: NSPoint(x: point.x - box.width / 2, y: point.y - box.height / 2))
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white]))
    }

    private func buttonCenters(_ x: CGFloat) -> [(MusicCommand, CGFloat)] {
        [(.previous, x - 58), (.toggle, x - 28), (.next, x + 2)]
    }

    private func drawControls(_ ctx: CGContext, _ track: Track, middle: CGPoint) {
        let y = middle.y
        for (command, x) in buttonCenters(middle.x) {
            switch command {
            case .previous:
                ctx.setFillColor(Look.rgb(255, 255, 255, 0.66))
                ctx.fill(NSRect(x: x - 7, y: y - 6, width: 2, height: 12))
                triangle(ctx, tip: CGPoint(x: x - 4, y: y), width: 10, height: 12)
            case .next:
                ctx.setFillColor(Look.rgb(255, 255, 255, 0.66))
                ctx.fill(NSRect(x: x + 5, y: y - 6, width: 2, height: 12))
                triangle(ctx, tip: CGPoint(x: x + 4, y: y), width: -10, height: 12)
            case .toggle:
                ctx.setFillColor(Look.green)
                if track.playing {
                    ctx.fill(NSRect(x: x - 5, y: y - 7, width: 4, height: 14))
                    ctx.fill(NSRect(x: x + 1, y: y - 7, width: 4, height: 14))
                } else {
                    triangle(ctx, tip: CGPoint(x: x + 7, y: y), width: -12, height: 14)
                }
            }
        }
        // Websites do not share their length, so the site's name stands in for the time left.
        let left = Int(track.remaining.rounded())
        let label = track.duration > 0
            ? text(String(format: "-%d:%02d", left / 60, left % 60), strong: true)
            : text(track.artist, strong: false)
        let size = label.size()
        label.draw(at: NSPoint(x: middle.x + Look.halfText - size.width - 4, y: y - size.height / 2))
    }

    override func mouseDown(with event: NSEvent) {
        guard page.mode == .music, page.index == 0, case .track = music else { return }
        let p = convert(event.locationInWindow, from: nil)
        for (command, x) in buttonCenters(center.value) where abs(p.x - x) < 15 && p.y > barHeight {
            onCommand?(command)
        }
    }

    /// Draws one line. If it does not fit, it waits, then scrolls in a loop.
    private func marquee(_ ctx: CGContext, _ pieces: [Piece], in area: NSRect) {
        let gap: CGFloat = 8, loopGap: CGFloat = 44, edge: CGFloat = 16
        var labels: [(CGFloat, NSAttributedString)] = []
        var icons: [(CGFloat, NSImage)] = []
        var width: CGFloat = 0
        for (index, piece) in pieces.enumerated() {
            if index > 0 { width += gap }
            switch piece {
            case .strong(let s), .soft(let s):
                var strong = false
                if case .strong = piece { strong = true }
                let label = text(s, strong: strong)
                labels.append((width, label))
                width += ceil(label.size().width)
            case .icon(let image):
                icons.append((width, image))
                width += 18
            }
        }

        let scrolls = width > area.width
        var starts = [area.minX + (area.width - width) / 2]
        var travelled: CGFloat = 0
        if scrolls {
            travelled = (max(0, pageAge - 1.8) * Prefs.textSpeed).truncatingRemainder(dividingBy: width + loopGap)
            starts = [area.minX - travelled, area.minX - travelled + width + loopGap]
        }

        ctx.saveGState()
        ctx.clip(to: area)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for start in starts where start < area.maxX {
            for (x, label) in labels {
                label.draw(at: NSPoint(x: start + x, y: area.midY - label.size().height / 2))
            }
            for (x, image) in icons {
                image.draw(in: NSRect(x: start + x, y: area.midY - 9, width: 18, height: 18),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        if scrolls {
            // Fade the text out towards the edges it is cut off at.
            let clear = Look.rgb(0, 0, 0, 0), full = Look.rgb(0, 0, 0, 1)
            ctx.setBlendMode(.destinationIn)
            linear(ctx, [travelled > 0.5 ? clear : full, full, full, clear],
                   [0, edge / area.width, 1 - edge * 2 / area.width, 1],
                   from: CGPoint(x: area.minX, y: 0), to: CGPoint(x: area.maxX, y: 0))
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func text(_ string: String, strong: Bool) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: strong ? .semibold : .regular),
            .foregroundColor: NSColor(white: 1, alpha: strong ? 1 : 0.74),
        ])
    }

    private func triangle(_ ctx: CGContext, tip: CGPoint, width: CGFloat, height: CGFloat) {
        let path = CGMutablePath()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: tip.x + width, y: tip.y - height / 2))
        path.addLine(to: CGPoint(x: tip.x + width, y: tip.y + height / 2))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.fillPath()
    }

    private func lit(_ c: [CGFloat], _ a: CGFloat) -> CGColor {
        Look.rgb(min(255, c[0] + 60), min(255, c[1] + 60), min(255, c[2] + 60), a)
    }

    private func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)
    }

    private func linear(_ ctx: CGContext, _ colors: [CGColor], _ stops: [CGFloat], from: CGPoint, to: CGPoint) {
        guard let g = gradient(colors, stops) else { return }
        ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func radial(_ ctx: CGContext, _ color: CGColor, at point: CGPoint, radius: CGFloat) {
        guard let g = gradient([color, color.withA(0)], [0, 1]) else { return }
        ctx.drawRadialGradient(g, startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
    }
}

final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: - Reading the Mac

func runTool(_ tool: String, _ arguments: [String]) -> (output: String, error: String) {
    let process = Process(), out = Pipe(), err = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = out
    process.standardError = err
    do { try process.run() } catch { return ("", "\(error)") }
    let output = out.fileHandleForReading.readDataToEndOfFile()
    let error = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (String(decoding: output, as: UTF8.self), String(decoding: error, as: UTF8.self))
}

/// Notes for troubleshooting, in ~/Library/Logs/Dewbar.log. Positions only, started fresh at each launch.
enum Log {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Dewbar.log")
    static var text = ""

    static func add(_ line: String) {
        guard text.count < 20_000 else { return }
        text += line + "\n"
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Reads a number that may use a decimal comma, as some system languages do.
func number(_ s: String) -> Double {
    Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) ?? 0
}

final class WiFiReader {
    private struct Counters {
        var down: UInt32
        var up: UInt32
        var at: Date
    }
    private var last: Counters?

    func pieces() -> [Piece] {
        guard let wifi = CWWiFiClient.shared().interface(), let name = wifi.interfaceName else {
            return [.strong("No Wi\u{2011}Fi on this Mac")]
        }
        guard wifi.powerOn() else { return [.strong("Wi\u{2011}Fi is off")] }
        let link = wifi.transmitRate()
        guard link > 0 else { return [.strong("Wi\u{2011}Fi"), .soft("Not connected")] }

        var line: [Piece] = [.strong(wifi.ssid() ?? "Wi\u{2011}Fi")]
        if let now = counters(name) {
            let seconds = last.map { now.at.timeIntervalSince($0.at) } ?? 0
            if let before = last, seconds > 0.2, seconds < 5 {
                line.append(.soft(speed(now.down &- before.down, seconds) + " down"))
                line.append(.soft("\u{00B7}"))
                line.append(.soft(speed(now.up &- before.up, seconds) + " up"))
            } else {
                line.append(.soft("Measuring\u{2026}"))
            }
            last = now
        }
        let signal = wifi.rssiValue()
        line.append(.soft("\u{00B7}"))
        line.append(.soft(signal > -60 ? "Strong signal" : (signal > -72 ? "Fair signal" : "Weak signal")))
        return line
    }

    private func speed(_ bytes: UInt32, _ seconds: Double) -> String {
        let mbps = Double(bytes) * 8 / seconds / 1_000_000
        return String(format: mbps >= 10 ? "%.0f Mbps" : "%.1f Mbps", mbps)
    }

    /// Total bytes received and sent on the Wi-Fi interface.
    private func counters(_ name: String) -> Counters? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var next = first
        while let entry = next {
            next = entry.pointee.ifa_next
            guard let address = entry.pointee.ifa_addr, Int32(address.pointee.sa_family) == AF_LINK,
                  String(cString: entry.pointee.ifa_name) == name, let data = entry.pointee.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            return Counters(down: stats.ifi_ibytes, up: stats.ifi_obytes, at: Date())
        }
        return nil
    }
}

struct Battery {
    var percent: Int
    var plugged: Bool
    var charging: Bool
    var minutesLeft: Int
    var minutesToFull: Int

    static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d["Type"] as? String == "InternalBattery" else { continue }
            return Battery(percent: d["Current Capacity"] as? Int ?? 0,
                           plugged: d["Power Source State"] as? String == "AC Power",
                           charging: d["Is Charging"] as? Bool ?? false,
                           minutesLeft: d["Time to Empty"] as? Int ?? -1,
                           minutesToFull: d["Time to Full Charge"] as? Int ?? -1)
        }
        return nil
    }

    var headline: String {
        if plugged {
            if charging { return minutesToFull > 0 ? "Full in \(Battery.time(minutesToFull))" : "Charging" }
            return percent >= 95 ? "Fully charged" : "Plugged in, \(percent)%"
        }
        return minutesLeft > 0 ? "\(Battery.time(minutesLeft)) left" : "\(percent)% left"
    }

    var symbol: String {
        if plugged { return "battery.100.bolt" }
        if percent < 13 { return "battery.0" }
        if percent < 38 { return "battery.25" }
        if percent < 63 { return "battery.50" }
        if percent < 88 { return "battery.75" }
        return "battery.100"
    }

    static func time(_ m: Int) -> String {
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

/// Adds up CPU use per app, helper processes included, and returns the path of the busiest one.
func busiestApp(among paths: [String]) -> String? {
    var totals: [String: Double] = [:]
    for row in runTool("/bin/ps", ["-axo", "pcpu=,comm="]).output.split(separator: "\n") {
        let cells = row.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard cells.count == 2 else { continue }
        let command = cells[1].trimmingCharacters(in: .whitespaces)
        if let path = paths.first(where: { command.hasPrefix($0 + "/") }) {
            totals[path, default: 0] += number(String(cells[0]))
        }
    }
    guard let top = totals.max(by: { $0.value < $1.value }), top.value > 3 else { return nil }
    return top.key
}

struct Browser {
    var id: String
    var pid: Int32
}

/// Songs and videos playing on a website. Asks a browser for its tabs only once it has
/// played something, and only keeps tabs on the sites listed here.
enum WebPlayer {
    static let browsers = ["com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac", "com.brave.Browser"]
    static let safari = "com.apple.Safari"
    static let sites: [(address: String, name: String)] = [
        ("music.youtube.com/", "YouTube Music"), ("youtube.com/watch", "YouTube"), ("youtube.com/live/", "YouTube"),
        ("youtube.com/shorts/", "YouTube"), ("open.spotify.com/", "Spotify"), ("soundcloud.com/", "SoundCloud"),
        ("jiosaavn.com/", "JioSaavn"), ("gaana.com/", "Gaana"), ("hotstar.com/", "Hotstar"),
        ("netflix.com/watch", "Netflix"), ("primevideo.com/", "Prime Video"),
    ]

    /// Browsers tell macOS not to sleep while they play something. This reads those notes.
    static func isPlaying(_ browser: Browser, notes: [Substring]) -> Bool {
        notes.contains { note in
            let line = note.lowercased()
            let ours = note.contains("pid \(browser.pid)(") || (browser.id == safari && line.contains("webkit"))
            return ours && ["audio", "video", "media"].contains { line.contains($0) }
        }
    }

    static func track(in browser: Browser, playing: Bool) -> (track: Track?, denied: Bool) {
        let test = sites.map { "u contains \"\($0.address)\"" }.joined(separator: " or ")
        let title = browser.id == safari ? "name" : "title"
        let front = browser.id == safari ? "index of current tab of w" : "active tab index of w"
        let script = """
        set found to ""
        set gap to character id 9
        tell application id "\(browser.id)"
          repeat with w in windows
            try
              set addresses to URL of tabs of w
              set names to \(title) of tabs of w
              set chosen to \(front)
              repeat with i from 1 to count of addresses
                set u to (item i of addresses) as text
                if \(test) then
                  set found to found & (i = chosen) & gap & u & gap & (item i of names) & linefeed
                end if
              end repeat
            end try
          end repeat
        end tell
        return found
        """
        let result = runTool("/usr/bin/osascript", ["-e", script])
        let rows = result.output.split(separator: "\n")
            .map { $0.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map { String($0) } }
            .filter { $0.count == 3 }
        // The tab in front wins; a browser does not say which tab makes the sound.
        guard let row = rows.first(where: { $0[0] == "true" }) ?? rows.first else {
            return (nil, result.error.contains("-1743"))
        }
        let site = sites.first { row[1].contains($0.address) }?.name ?? "Browser"
        return (Track(player: browser.id, playing: playing, title: clean(row[2]), artist: site, duration: 0,
                      position: 0, artwork: cover(row[1]), readAt: Date()), false)
    }

    /// "(18) Song name - YouTube" becomes "Song name".
    private static func clean(_ title: String) -> String {
        var name = title
        if let count = name.range(of: "^\\([0-9]+\\) ", options: .regularExpression) { name.removeSubrange(count) }
        for end in [" - YouTube Music", " - YouTube"] where name.hasSuffix(end) { name.removeLast(end.count) }
        return name
    }

    private static func cover(_ address: String) -> String {
        guard address.contains("youtube.com/"), let parts = URLComponents(string: address) else { return "" }
        var id = parts.queryItems?.first { $0.name == "v" }?.value ?? ""
        if id.isEmpty, parts.path.hasPrefix("/live/") || parts.path.hasPrefix("/shorts/") {
            id = parts.path.split(separator: "/").last.map { String($0) } ?? ""
        }
        return id.isEmpty ? "" : "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"
    }
}

/// Presses the play, next or previous key, which macOS sends to whatever is playing.
/// Needs the Accessibility permission.
func pressMediaKey(_ command: MusicCommand) {
    let key: Int
    switch command {
    case .toggle: key = 16
    case .next: key = 17
    case .previous: key = 18
    }
    for state in [0xA, 0xB] {       // down, then up
        let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                       modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                       timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                       data1: (key << 16) | (state << 8), data2: -1)
        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}

enum Player {
    /// Browsers that have played something since Dewbar started. Used only on the reading queue.
    private static var heard: Set<String> = []

    static let spotify = "com.spotify.client"
    static let music = "com.apple.Music"

    /// Runs off the main thread. The first call makes macOS ask for permission.
    static func read(_ running: [String], browsers: [Browser]) -> MusicState {
        var paused: Track?
        var denied = false
        for id in running {
            let art = id == spotify ? "(artwork url of t)" : "\"\""
            let script = """
            tell application id "\(id)"
              if player state is stopped then return ""
              set t to current track
              set a to (player state as text) & linefeed & (name of t) & linefeed & (artist of t)
              return a & linefeed & (duration of t) & linefeed & (player position) & linefeed & \(art)
            end tell
            """
            let result = runTool("/usr/bin/osascript", ["-e", script])
            if result.error.contains("-1743") { denied = true }
            let rows = result.output.components(separatedBy: "\n")
            guard rows.count >= 6 else { continue }
            let track = Track(player: id, playing: rows[0] == "playing", title: rows[1], artist: rows[2],
                              duration: number(rows[3]) / (id == spotify ? 1000 : 1),
                              position: number(rows[4]), artwork: rows[5], readAt: Date())
            if track.playing { return .track(track) }
            if paused == nil { paused = track }
        }
        if !browsers.isEmpty {
            let notes = runTool("/usr/bin/pmset", ["-g", "assertions"]).output.split(separator: "\n")
            let states = browsers.map { (browser: $0, playing: WebPlayer.isPlaying($0, notes: notes)) }
            for state in states.sorted(by: { $0.playing && !$1.playing }) {
                if state.playing { heard.insert(state.browser.id) }
                guard heard.contains(state.browser.id) else { continue }
                let found = WebPlayer.track(in: state.browser, playing: state.playing)
                if found.denied { denied = true }
                guard let track = found.track else { continue }
                if track.playing { return .track(track) }
                if paused == nil { paused = track }
            }
        }
        if let paused = paused { return .track(paused) }
        return denied ? .denied : .nothing
    }
}

// MARK: - Weather and calendar

struct Weather {
    var now: Int
    var high: Int
    var low: Int
    var summary: String
    var symbol: String
}

/// Weather from open-meteo.com. Sends the position rounded to about 10 km, and nothing else.
final class WeatherReader: NSObject, CLLocationManagerDelegate {
    var onChange: ((Weather?, String) -> Void)?
    private let location = CLLocationManager()
    private var readAt = Date.distantPast
    private var waiting = false

    private struct Reply: Decodable {
        struct Current: Decodable {
            var temperature_2m: Double
            var weather_code: Int
            var is_day: Int
        }
        struct Daily: Decodable {
            var temperature_2m_max: [Double]
            var temperature_2m_min: [Double]
        }
        var current: Current
        var daily: Daily
    }

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    /// Call as often as you like; it looks again every 15 minutes, or every minute after a problem.
    func refresh() {
        guard !waiting, Date().timeIntervalSince(readAt) > 0 else { return }
        switch location.authorizationStatus {
        case .notDetermined:
            location.requestWhenInUseAuthorization()
            onChange?(nil, "Allow location to see the weather")
        case .denied, .restricted:
            onChange?(nil, "Allow location to see the weather")
        default:
            waiting = true
            location.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard waiting, let place = locations.last?.coordinate else { return }
        fetch(latitude: place.latitude, longitude: place.longitude)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil, "Couldn\u{2019}t find your location")
    }

    private func fetch(latitude: Double, longitude: Double) {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.open-meteo.com"
        parts.path = "/v1/forecast"
        let fahrenheit = Locale.current.measurementSystem == .us
        parts.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        guard let url = parts.url else {
            finish(nil, "Weather isn\u{2019}t available")
            return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let reply = data.flatMap { try? JSONDecoder().decode(Reply.self, from: $0) }
            DispatchQueue.main.async {
                guard let reply = reply, let high = reply.daily.temperature_2m_max.first,
                      let low = reply.daily.temperature_2m_min.first else {
                    self?.finish(nil, "Weather isn\u{2019}t available")
                    return
                }
                let look = WeatherReader.describe(reply.current.weather_code, day: reply.current.is_day == 1)
                self?.finish(Weather(now: Int(reply.current.temperature_2m.rounded()), high: Int(high.rounded()),
                                     low: Int(low.rounded()), summary: look.0, symbol: look.1), "")
            }
        }.resume()
    }

    private func finish(_ weather: Weather?, _ note: String) {
        waiting = false
        readAt = Date().addingTimeInterval(weather == nil ? 60 : 900)
        onChange?(weather, note)
    }

    private static func describe(_ code: Int, day: Bool) -> (String, String) {
        switch code {
        case 0: return ("Clear", day ? "sun.max.fill" : "moon.stars.fill")
        case 1, 2: return ("Partly cloudy", day ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: return ("Cloudy", "cloud.fill")
        case 45, 48: return ("Fog", "cloud.fog.fill")
        case 51...57: return ("Drizzle", "cloud.drizzle.fill")
        case 61...67: return ("Rain", "cloud.rain.fill")
        case 71...77, 85, 86: return ("Snow", "cloud.snow.fill")
        case 80...82: return ("Showers", "cloud.heavyrain.fill")
        case 95...99: return ("Thunderstorm", "cloud.bolt.rain.fill")
        default: return ("", "cloud.fill")
        }
    }
}

struct NextEvent {
    var title: String
    var when: String
}

/// The next event today or tomorrow. Read on this Mac and sent nowhere.
final class CalendarReader {
    private let events = EKEventStore()
    private var asked = false

    // 3 is full access, 0 is not asked yet. The names differ between macOS versions.
    static var access: Int { EKEventStore.authorizationStatus(for: .event).rawValue }

    func ask() {
        guard !asked else { return }
        asked = true
        #if compiler(>=5.9)
        if #available(macOS 14.0, *) {
            events.requestFullAccessToEvents { _, _ in }
            return
        }
        #endif
        events.requestAccess(to: .event) { _, _ in }
    }

    func next() -> (event: NextEvent?, note: String) {
        if CalendarReader.access == 0 {
            ask()
            return (nil, "Allow calendars to see your next event")
        }
        guard CalendarReader.access == 3 else { return (nil, "Allow calendars to see your next event") }
        let now = Date(), calendar = Calendar.current
        guard let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) else { return (nil, "") }
        let found = events.events(matching: events.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
        guard let event = found.first, let start = event.startDate else { return (nil, "Nothing planned today or tomorrow") }

        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        let when: String
        if minutes <= 0 {
            when = "now"
        } else if minutes < 60 {
            when = "in \(minutes) min"
        } else {
            let clock = DateFormatter.localizedString(from: start, dateStyle: .none, timeStyle: .short)
            when = calendar.isDateInTomorrow(start) ? "tomorrow \(clock)" : clock
        }
        return (NextEvent(title: event.title ?? "Event", when: when), "")
    }
}

// MARK: - Apple's own icons

/// Finds where macOS draws its Wi-Fi, battery, Now Playing and clock icons, so Dewbar does not need copies of them.
/// Reads only the names and positions of menu bar icons. Needs the Accessibility permission.
final class AppleIcons {
    private(set) var frames: [Mode: NSRect] = [:]
    private(set) var readAt = Date.distantPast
    private var logged = false

    var allowed: Bool { AXIsProcessTrusted() }

    /// macOS shows its own dialog, with a button that opens the right settings page.
    func askPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func refresh(ignoring ours: [NSRect]) {
        readAt = Date()
        guard allowed else {
            frames = [:]
            return
        }
        guard let screen = NSScreen.screens.first,
              let owner = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first
        else { return }
        let element = AXUIElementCreateApplication(owner.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.3)
        guard let bar = attribute(element, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let icons = attribute(bar as! AXUIElement, "AXChildren") as? [AXUIElement], !icons.isEmpty else {
            if !logged { Log.add("Apple icons: could not read the menu bar") }
            logged = true
            return
        }

        var exact: [Mode: NSRect] = [:]
        var similar: [Mode: NSRect] = [:]
        for icon in icons {
            guard let frame = position(of: icon, on: screen), frame.width > 4 else { continue }
            let id = (attribute(icon, "AXIdentifier") as? String ?? "").lowercased()
            let label = (attribute(icon, "AXDescription") as? String ?? "").lowercased()
            if !logged, id.hasPrefix("com.apple") { Log.add("Apple icon \(id) at \(frame)") }
            if ours.contains(where: { $0.intersects(frame) }) { continue }
            for (mode, words) in [(Mode.wifi, ["wifi", "wi-fi", "wi\u{2011}fi"]), (Mode.battery, ["battery"]),
                                   (Mode.music, ["now-playing", "nowplaying", "now playing"]), (Mode.clock, ["clock"])] {
                if id.hasPrefix("com.apple"), words.contains(where: { id.contains($0) }) {
                    exact[mode] = frame
                } else if words.contains(where: { label.contains($0) }) {
                    similar[mode] = frame
                }
            }
        }
        frames = similar.merging(exact) { _, better in better }
        if !logged { Log.add("Apple icons in use: \(frames)") }
        logged = true
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func position(of icon: AXUIElement, on screen: NSScreen) -> NSRect? {
        guard let p = attribute(icon, "AXPosition"), let s = attribute(icon, "AXSize"),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        // Accessibility measures from the top of the main screen, windows from the bottom.
        return NSRect(x: point.x, y: screen.frame.maxY - point.y - size.height, width: size.width, height: size.height)
    }
}

// MARK: - App

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let view = StripView(frame: .zero)
    private let panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
    private let apple = AppleIcons()
    private var items: [Mode: NSStatusItem] = [:]
    private var clicked: Mode?
    private var ticker: Timer?
    private var lastTick = Date()
    private var lastInside = Date.distantPast
    private var lastRead = Date.distantPast
    private var introUntil: Date?
    private var menuIsOpen = false
    private var pointerOnIcon = false
    private var loggedHover = false

    private let wifi = WiFiReader()
    private let location = CLLocationManager()
    private let weather = WeatherReader()
    private let calendar = CalendarReader()
    private var eventsReadAt = Date.distantPast
    private var hoverSince: Date?
    private var settingsWindow: NSWindow?
    private let work = DispatchQueue(label: "dewbar.read")
    private var readingMusic = false
    private var readingApps = false
    private var artworkKey = ""
    private var trustClickUntil = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.add("Dewbar 1.3 on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        apple.refresh(ignoring: [])
        syncIcons()

        weather.onChange = { [weak self] weather, note in
            self?.view.weather = weather
            self?.view.weatherNote = note
        }
        // Opened by a person, not by macOS at login: show the window.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin { openSettings() }

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .mainMenu         // above the menu bar's background, below its icons
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view
        view.onCommand = { [weak self] command in self?.send(command) }

        // Look at the pointer a few times a second. Recent macOS versions draw the menu bar
        // in another process, so enter and move events for our icons cannot be relied on.
        let watch = Timer(timeInterval: 0.08, target: self, selector: #selector(wakeIfHovering), userInfo: nil, repeats: true)
        watch.tolerance = 0.02
        RunLoop.main.add(watch, forMode: .common)

        let slow = Timer(timeInterval: 60, target: self, selector: #selector(refreshBattery), userInfo: nil, repeats: true)
        slow.tolerance = 10
        RunLoop.main.add(slow, forMode: .common)

        // Open once by itself, so it is clear the app is running.
        perform(#selector(sayHello), with: nil, afterDelay: 1)
    }

    /// Opening Dewbar again from Finder, Launchpad or Spotlight shows its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    @objc private func sayHello() {
        for mode in Mode.allCases { Log.add("icon \(mode): \(iconFrame(mode).map { "\($0)" } ?? "not found")") }
        for screen in NSScreen.screens { Log.add("screen \(screen.frame), usable \(screen.visibleFrame)") }
        introUntil = Date().addingTimeInterval(4)
        startTicking()
    }

    /// Works from Apple's icons. Adds its own only if that is switched on in the window,
    /// and then only where Apple's icon is missing.
    private func syncIcons() {
        for mode in [Mode.wifi, Mode.battery, Mode.music] {
            let wanted = Prefs.ownIcons && Prefs.isOn(mode) && apple.frames[mode] == nil
                && (mode != .battery || Battery.read() != nil)
            if wanted {
                addIcon(mode)
            } else if let item = items.removeValue(forKey: mode) {
                NSStatusBar.system.removeStatusItem(item)
            }
        }
    }

    private func addIcon(_ mode: Mode) {
        guard items[mode] == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "dewbar.\(mode)"
        item.menu = makeMenu()
        items[mode] = item
        switch mode {
        case .wifi: setIcon(.wifi, "wifi", "Wi-Fi")
        case .music: setIcon(.music, "play.circle", "Music")
        case .battery: setIcon(.battery, Battery.read()?.symbol ?? "battery.100", "Battery")
        case .clock: break
        }
    }

    private func ownFrame(_ mode: Mode) -> NSRect? { items[mode]?.button?.window?.frame }

    private func setIcon(_ mode: Mode, _ symbol: String, _ label: String) {
        guard let button = items[mode]?.button else { return }
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) {
            image.isTemplate = true
            button.image = image
        } else {
            button.title = label
        }
    }

    @objc private func refreshBattery() {
        guard let battery = Battery.read() else { return }
        setIcon(.battery, battery.symbol, "Battery")
    }

    // MARK: Hover

    private func iconFrame(_ mode: Mode) -> NSRect? {
        apple.frames[mode] ?? ownFrame(mode)
    }

    private func hoveredMode() -> Mode? {
        let p = NSEvent.mouseLocation
        let mode = Mode.allCases.first { mode in
            guard Prefs.isOn(mode), let f = iconFrame(mode) else { return false }
            // Apple's icons are a little shorter than the bar, so take in the whole height of it.
            return p.x >= f.minX - 3 && p.x <= f.maxX + 3 && p.y >= f.minY - 5 && p.y <= f.maxY + 8
        }
        // A click opens Apple's own menu, so stay out of its way until the pointer leaves the icon.
        if mode != clicked { clicked = nil }
        if let mode = mode, items[mode] == nil, NSEvent.pressedMouseButtons != 0 { clicked = mode }
        return clicked == nil ? mode : nil
    }

    @objc private func wakeIfHovering() {
        refreshAppleIcons()
        guard ticker == nil, !menuIsOpen, hoveredMode() != nil else {
            hoverSince = nil
            return
        }
        let since = hoverSince ?? Date()
        hoverSince = since
        if Date().timeIntervalSince(since) >= Prefs.delay { startTicking() }
    }

    /// Icons move when others come and go. Look again when the pointer is near the menu bar,
    /// and every few seconds until permission is given.
    private func refreshAppleIcons() {
        let age = Date().timeIntervalSince(apple.readAt)
        let p = NSEvent.mouseLocation
        let nearTop = NSScreen.screens.contains { $0.frame.insetBy(dx: 0, dy: -2).contains(p) && p.y > $0.frame.maxY - 60 }
        guard (nearTop && ticker == nil && age > 1) || (apple.frames.isEmpty && age > 3) else { return }
        apple.refresh(ignoring: Mode.allCases.compactMap { ownFrame($0) })
        syncIcons()
    }

    private func startTicking() {
        guard ticker == nil else { return }
        lastTick = Date()
        lastRead = .distantPast
        let fps = max(60, NSScreen.main?.maximumFramesPerSecond ?? 60)
        let timer = Timer(timeInterval: 1 / Double(fps), target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// Runs once per frame, only while the strip is on screen.
    @objc private func tick() {
        let now = Date()
        let dt = CGFloat(min(1.0 / 30, now.timeIntervalSince(lastTick)))
        lastTick = now

        var mode = menuIsOpen ? nil : hoveredMode()
        pointerOnIcon = mode != nil
        if pointerOnIcon { introUntil = nil }
        if pointerOnIcon, !loggedHover {
            loggedHover = true
            Log.add("first hover: \(String(describing: mode))")
        }
        if mode == nil, !menuIsOpen, let until = introUntil {
            if now < until { mode = Prefs.isOn(.wifi) ? .wifi : nil } else { introUntil = nil }
        }

        let p = NSEvent.mouseLocation
        let local = NSPoint(x: p.x - panel.frame.minX, y: panel.frame.maxY - p.y)
        let inBody = view.openMode != nil && panel.isVisible && view.bodyRect.contains(local)
        view.pointerInside = inBody
        if panel.ignoresMouseEvents == inBody { panel.ignoresMouseEvents = !inBody }

        if let mode = mode {
            lastInside = now
            open(mode)
        } else if inBody && !menuIsOpen {
            lastInside = now
        } else if menuIsOpen || now.timeIntervalSince(lastInside) > 0.18 {
            view.hide()
        }

        if let current = view.openMode, now.timeIntervalSince(lastRead) >= 1 {
            lastRead = now
            read(current)
        }

        view.step(dt, calm: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if view.isGone {
            panel.orderOut(nil)
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func open(_ mode: Mode) {
        guard let icon = iconFrame(mode) else { return }
        let middle = NSPoint(x: icon.midX, y: icon.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) else { return }
        if view.openMode != mode { lastRead = .distantPast }

        let measured = screen.frame.maxY - screen.visibleFrame.maxY
        view.barHeight = measured >= 20 && measured <= 60 ? measured : max(24, icon.height)
        let look = items.values.first?.button?.effectiveAppearance ?? NSApplication.shared.effectiveAppearance
        view.darkBar = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let height = view.barHeight + Look.deepest + 20
        let frame = NSRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }

        let limit = screen.frame.width - Look.halfFlat - 16
        view.show(mode, at: min(icon.midX - screen.frame.minX, limit))
        if !panel.isVisible {
            panel.orderFrontRegardless()
            Log.add("strip shown for \(mode) in \(panel.frame), visible: \(panel.isVisible)")
        }
    }

    // MARK: Live data

    private func read(_ mode: Mode) {
        switch mode {
        case .wifi:
            // macOS only reveals the network name to apps with location access.
            if pointerOnIcon, location.authorizationStatus == .notDetermined {
                location.requestWhenInUseAuthorization()
            }
            view.lines[.wifi] = wifi.pieces()
        case .battery: readBattery()
        case .music: readMusic()
        case .clock: readDay()
        }
    }

    private func readDay() {
        if Prefs.weather {
            weather.refresh()
        } else {
            view.weather = nil
            view.weatherNote = "Weather is off"
        }
        // Until access is given, look every time, so the answer shows at once.
        if CalendarReader.access != 3 || Date().timeIntervalSince(eventsReadAt) > 20 {
            eventsReadAt = Date()
            let found = calendar.next()
            view.nextEvent = found.event
            view.eventNote = found.note
        }
    }

    private func readBattery() {
        guard let battery = Battery.read() else { return }
        setIcon(.battery, battery.symbol, "Battery")
        let head = Piece.strong(battery.headline)
        if view.lines[.battery] == nil { view.lines[.battery] = [head] }
        guard !readingApps else { return }
        readingApps = true

        let paths = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL?.path }
        work.async { [weak self] in
            let top = busiestApp(among: paths)
            DispatchQueue.main.async { self?.showBattery(head, busiest: top) }
        }
    }

    private func showBattery(_ head: Piece, busiest path: String?) {
        readingApps = false
        var line = [head]
        if let path = path, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == path }) {
            if let icon = app.icon { line.append(.icon(icon)) }
            line.append(.soft("\(app.localizedName ?? "An app") is using the most CPU"))
        } else {
            line.append(.soft("Nothing heavy running"))
        }
        view.lines[.battery] = line
    }

    private func readMusic() {
        guard !readingMusic else { return }
        let running = [Player.spotify, Player.music].filter {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }
        let browsers = WebPlayer.browsers.compactMap { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first
                .map { Browser(id: id, pid: $0.processIdentifier) }
        }
        guard !running.isEmpty || !browsers.isEmpty else {
            view.music = .nothing
            return
        }
        readingMusic = true
        work.async { [weak self] in
            let state = Player.read(running, browsers: browsers)
            DispatchQueue.main.async { self?.showMusic(state) }
        }
    }

    private func showMusic(_ state: MusicState) {
        readingMusic = false
        // Just after a click, readings can still be from before it.
        if Date() < trustClickUntil, case .track(let old) = view.music, case .track(let new) = state,
           old.player == new.player { return }
        view.music = state
        if case .track(let track) = state { loadArtwork(track) }
    }

    /// Spotify and YouTube have a web address for the cover. Otherwise the app's icon is shown.
    private func loadArtwork(_ track: Track) {
        let key = track.artwork.isEmpty ? track.player : track.artwork
        guard key != artworkKey else { return }
        artworkKey = key
        view.artwork = NSRunningApplication.runningApplications(withBundleIdentifier: track.player).first?.icon
        guard let url = URL(string: track.artwork), url.scheme == "https" else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data else { return }
            DispatchQueue.main.async { self?.showArtwork(data, for: key) }
        }.resume()
    }

    private func showArtwork(_ data: Data, for key: String) {
        guard artworkKey == key, let image = NSImage(data: data) else { return }
        view.artwork = image
    }

    private func send(_ command: MusicCommand) {
        guard case .track(var track) = view.music else { return }
        if command == .toggle {
            // Show the change at once; the next reading confirms it.
            track.position = track.duration - track.remaining
            track.readAt = Date()
            track.playing.toggle()
            view.music = .track(track)
            trustClickUntil = Date().addingTimeInterval(WebPlayer.browsers.contains(track.player) ? 5 : 1)
        }
        if WebPlayer.browsers.contains(track.player) {
            if apple.allowed { pressMediaKey(command) } else { apple.askPermission() }
            return
        }
        let script = "tell application id \"\(track.player)\" to \(command.rawValue)"
        work.async { [weak self] in
            _ = runTool("/usr/bin/osascript", ["-e", script])
            DispatchQueue.main.async { self?.lastRead = .distantPast }
        }
    }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.tag = 1
        let borrow = NSMenuItem(title: "Customize Dewbar\u{2026}", action: #selector(openSettings), keyEquivalent: "")
        borrow.tag = 2
        let rows = [
            login,
            borrow,
            NSMenuItem(title: "View on GitHub", action: #selector(openRepo), keyEquivalent: ""),
            NSMenuItem.separator(),
            NSMenuItem(title: "Quit Dewbar", action: #selector(quit), keyEquivalent: "q"),
        ]
        for row in rows {
            row.target = self
            menu.addItem(row)
        }
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        introUntil = nil
        menu.item(withTag: 1)?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

    // MARK: Window

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Dewbar"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(
                askAccessibility: { [weak self] in
                    self?.apple.askPermission()
                    self?.openAccessibility()
                },
                iconsChanged: { [weak self] in self?.syncIcons() }))
            window.center()
            settingsWindow = window
        }
        NSApplication.shared.setActivationPolicy(.regular)      // a Dock icon while the window is open
        NSApplication.shared.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()                  // even if macOS keeps another app in front
        Log.add("window opened, visible: \(settingsWindow?.isVisible ?? false)")
    }

    func windowWillClose(_ notification: Notification) {
        settingsWindow?.contentView = nil       // stops the live preview
        settingsWindow = nil
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openRepo() {
        if let url = URL(string: repoURL) { NSWorkspace.shared.open(url) }
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

// MARK: - The window

/// A live strip for the top of the window.
final class PreviewHost: NSView {
    private let strip = StripView(frame: .zero)
    private var timer: Timer?
    var mode = Mode.wifi

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        strip.barHeight = 30
        strip.lines = [
            .wifi: [.strong("Home 5G"), .soft("340 Mbps down"), .soft("\u{00B7}"), .soft("48 Mbps up")],
            .battery: [.strong("3 h 10 min left"), .soft("Nothing heavy running")],
        ]
        strip.music = .track(Track(player: "", playing: false, title: "Slow Sunday", artist: "Ama Wells",
                                   duration: 200, position: 59, artwork: "", readAt: Date()))
        strip.artwork = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white]))
        strip.weather = Weather(now: 27, high: 31, low: 22, summary: "Partly cloudy", symbol: "cloud.sun.fill")
        strip.nextEvent = NextEvent(title: "Design review", when: "in 25 min")
        addSubview(strip)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        strip.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let next = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(frameStep), userInfo: nil, repeats: true)
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    @objc private func frameStep() {
        strip.show(mode, at: bounds.midX)
        strip.step(1.0 / 60, calm: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

struct StripPreview: NSViewRepresentable {
    var mode: Mode
    func makeNSView(context: Context) -> PreviewHost { PreviewHost(frame: .zero) }
    func updateNSView(_ view: PreviewHost, context: Context) { view.mode = mode }
}

struct StripRow: View {
    let mode: Mode
    let symbol: String
    let title: String
    let detail: String
    let changed: () -> Void
    @AppStorage private var isOn: Bool
    @AppStorage private var left: String
    @AppStorage private var right: String

    init(_ mode: Mode, symbol: String, title: String, detail: String, changed: @escaping () -> Void) {
        self.mode = mode
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.changed = changed
        _isOn = AppStorage(wrappedValue: true, mode.key + ".on")
        _left = AppStorage(wrappedValue: Prefs.hex(mode.standardGlow[0]), mode.key + ".left")
        _right = AppStorage(wrappedValue: Prefs.hex(mode.standardGlow[1]), mode.key + ".right")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            ColorPicker("Left colour", selection: color($left), supportsOpacity: false).labelsHidden()
            ColorPicker("Right colour", selection: color($right), supportsOpacity: false).labelsHidden()
            Toggle(title, isOn: Binding(get: { isOn }, set: { isOn = $0; changed() }))
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func color(_ hex: Binding<String>) -> Binding<Color> {
        Binding(
            get: {
                let c = Prefs.parse(hex.wrappedValue) ?? [0, 0, 0]
                return Color(red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255)
            },
            set: { picked in
                guard let c = NSColor(picked).usingColorSpace(.sRGB) else { return }
                hex.wrappedValue = Prefs.hex([c.redComponent * 255, c.greenComponent * 255, c.blueComponent * 255])
            })
    }
}

struct SettingsView: View {
    let askAccessibility: () -> Void
    let iconsChanged: () -> Void

    @State private var shown = Mode.wifi
    @State private var allowed = AXIsProcessTrusted()
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @AppStorage("width") private var width = 112.0
    @AppStorage("speed") private var speed = 30.0
    @AppStorage("delay") private var delay = 0.0
    @AppStorage("weather") private var weather = true
    @AppStorage("ownIcons") private var ownIcons = false

    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(askAccessibility: @escaping () -> Void, iconsChanged: @escaping () -> Void) {
        self.askAccessibility = askAccessibility
        self.iconsChanged = iconsChanged
    }

    var body: some View {
        VStack(spacing: 0) {
            preview
            Form {
                if !allowed { permission }
                strips
                feel
                general
            }
            .formStyle(.grouped)
            footer
        }
        .frame(width: 520, height: 720)
        .onReceive(clock) { _ in allowed = AXIsProcessTrusted() }
    }

    private var preview: some View {
        VStack(spacing: 10) {
            StripPreview(mode: shown).frame(height: 142)
            Picker("Preview", selection: $shown) {
                Text("Wi-Fi").tag(Mode.wifi)
                Text("Battery").tag(Mode.battery)
                Text("Music").tag(Mode.music)
                Text("Clock").tag(Mode.clock)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .background(LinearGradient(colors: [Color(red: 0.62, green: 0.82, blue: 1), Color(red: 0.73, green: 0.66, blue: 1),
                                            Color(red: 0.56, green: 0.94, blue: 0.86)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var permission: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Allow Dewbar under Accessibility").fontWeight(.semibold)
                    Text("It needs this to find the icons in your menu bar. If Dewbar is already in the list, switch it off and on again.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Open Settings", action: askAccessibility)
            }
        }
    }

    private var strips: some View {
        Section("Strips") {
            StripRow(.wifi, symbol: "wifi", title: "Wi-Fi", detail: "Name, speed and signal", changed: iconsChanged)
            StripRow(.battery, symbol: "battery.75", title: "Battery", detail: "Time left and the busiest app", changed: iconsChanged)
            StripRow(.music, symbol: "play.circle", title: "Music", detail: "Uses Apple\u{2019}s Now Playing icon", changed: iconsChanged)
            StripRow(.clock, symbol: "calendar", title: "Date and time", detail: "Weather, week and next event", changed: iconsChanged)
            HStack {
                Spacer()
                Button("Reset colours") { Prefs.resetColors() }
            }
        }
    }

    private var feel: some View {
        Section("Feel") {
            Slider(value: $width, in: 112...170) { Text("Width") }
            Slider(value: $speed, in: 15...70) { Text("Text speed") }
            Slider(value: $delay, in: 0...0.8) { Text("Wait before opening") }
        }
    }

    private var general: some View {
        Section("General") {
            Toggle("Show the weather", isOn: $weather)
            Toggle("Open at login", isOn: Binding(get: { atLogin }, set: { setLogin($0) }))
            Toggle("Add Dewbar\u{2019}s own icons where Apple\u{2019}s are missing",
                   isOn: Binding(get: { ownIcons }, set: { ownIcons = $0; iconsChanged() }))
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if let url = URL(string: repoURL) { Link("GitHub", destination: url) }
            if let url = URL(string: "https://open-meteo.com/") { Link("Weather by Open-Meteo", destination: url) }
            Spacer()
            Button("Quit Dewbar") { NSApplication.shared.terminate(nil) }
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }
        atLogin = SMAppService.mainApp.status == .enabled
    }
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
