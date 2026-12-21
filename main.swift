// Dewbar: hover the menu bar and it melts into a small live strip.
// One file, no dependencies. Built on your Mac by install.sh. MIT licensed.

import AppKit
import CoreLocation
import CoreWLAN
import IOKit.ps
import ServiceManagement

let repoURL = "https://github.com/Bharathshiva24/dewbar"

// MARK: - Look

enum Look {
    static let depth: CGFloat = 38          // how far the strip hangs below the menu bar
    static let halfFlat: CGFloat = 112      // half the flat bottom edge
    static let shoulder: CGFloat = 72       // width of each S-curve
    static let halfText: CGFloat = 106      // half the visible text area
    static let base = rgb(11, 11, 12)
    static let green = rgb(76, 217, 114)

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
}

enum Mode: Int, CaseIterable {
    case wifi, battery, music

    /// Left and right glow, as red/green/blue 0-255.
    var glow: [[CGFloat]] {
        switch self {
        case .wifi: return [[36, 96, 230], [20, 150, 165]]
        case .battery: return [[214, 92, 20], [190, 130, 28]]
        case .music: return [[98, 54, 214], [30, 130, 58]]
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
        depth.target = !isOpen ? 0 : (switching ? Look.depth * 0.5 : Look.depth)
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

        let ready = min(1, max(0, (d / Look.depth - 0.55) / 0.4))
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
            travelled = (max(0, pageAge - 1.8) * 30).truncatingRemainder(dividingBy: width + loopGap)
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

// MARK: - Apple's own icons

/// Finds where macOS draws its Wi-Fi and battery icons, so Dewbar does not need copies of them.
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
            for (mode, words) in [(Mode.wifi, ["wifi", "wi-fi", "wi\u{2011}fi"]), (Mode.battery, ["battery"])] {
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

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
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
    private let work = DispatchQueue(label: "dewbar.read")
    private var readingMusic = false
    private var readingApps = false
    private var artworkKey = ""
    private var trustClickUntil = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.add("Dewbar 1.2 on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        apple.refresh(ignoring: [])
        syncIcons()
        addIcon(.music)         // macOS has no icon to borrow for this one
        if !apple.allowed { apple.askPermission() }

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

    /// Opening Dewbar again from Finder or Spotlight shows the strip.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sayHello()
        return false
    }

    @objc private func sayHello() {
        for mode in Mode.allCases { Log.add("icon \(mode): \(iconFrame(mode).map { "\($0)" } ?? "not found")") }
        for screen in NSScreen.screens { Log.add("screen \(screen.frame), usable \(screen.visibleFrame)") }
        introUntil = Date().addingTimeInterval(4)
        startTicking()
    }

    /// Uses Apple's icon where there is one, and adds our own only where there is not.
    private func syncIcons() {
        for mode in [Mode.wifi, Mode.battery] {
            if apple.frames[mode] != nil || (mode == .battery && Battery.read() == nil) {
                if let item = items.removeValue(forKey: mode) { NSStatusBar.system.removeStatusItem(item) }
            } else {
                addIcon(mode)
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
        case .music: setIcon(.music, "music.note", "Music")
        case .battery: setIcon(.battery, Battery.read()?.symbol ?? "battery.100", "Battery")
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
            guard let f = iconFrame(mode) else { return false }
            // The pointer can sit exactly on the top edge of the screen.
            return p.x >= f.minX && p.x <= f.maxX && p.y >= f.minY && p.y <= f.maxY + 1
        }
        // A click opens Apple's own menu, so stay out of its way until the pointer leaves the icon.
        if mode != clicked { clicked = nil }
        if let mode = mode, items[mode] == nil, NSEvent.pressedMouseButtons != 0 { clicked = mode }
        return clicked == nil ? mode : nil
    }

    @objc private func wakeIfHovering() {
        refreshAppleIcons()
        if ticker == nil, !menuIsOpen, hoveredMode() != nil { startTicking() }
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
            if now < until { mode = .wifi } else { introUntil = nil }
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
        if let look = (items[mode] ?? items[.music])?.button?.effectiveAppearance {
            view.darkBar = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        let height = view.barHeight + Look.depth + 20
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
        let borrow = NSMenuItem(title: "Use Apple\u{2019}s Icons\u{2026}", action: #selector(openAccessibility), keyEquivalent: "")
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
        menu.item(withTag: 2)?.isHidden = apple.allowed
    }

    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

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

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
