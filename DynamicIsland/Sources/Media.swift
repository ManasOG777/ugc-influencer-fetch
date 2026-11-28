import AppKit
import SwiftUI

/// Reads and controls Apple Music and Spotify through AppleScript.
final class MediaController: ObservableObject {
    enum Source: String {
        case spotify = "Spotify"
        case music = "Music"
        var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    }

    private struct TrackInfo {
        var playing: Bool
        var title: String
        var artist: String
        var album: String
        var artURL: String
        var duration: Double
        var position: Double
    }

    @Published private(set) var source: Source?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var position: Double = 0
    @Published private(set) var positionDate = Date()
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: Color = .white
    @Published private(set) var showActivity = false
    @Published private(set) var needsPermission = false

    private let queue = DispatchQueue(label: "island.media", qos: .userInitiated)
    private var timer: Timer?
    private var lastPlaying = Date.distantPast
    private var trackKey = ""

    var hasTrack: Bool { source != nil && !title.isEmpty }

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.poll() }
    }

    func currentPosition(at date: Date = Date()) -> Double {
        var p = position
        if isPlaying { p += date.timeIntervalSince(positionDate) }
        return duration > 0 ? min(max(0, p), duration) : max(0, p)
    }

    // MARK: Controls

    func playPause() {
        position = currentPosition()
        positionDate = Date()
        isPlaying.toggle()
        send("playpause")
    }

    func next() { send("next track") }
    func previous() { send("previous track") }

    func seek(to seconds: Double) {
        position = seconds
        positionDate = Date()
        send("set player position to \(String(format: "%.2f", seconds))")
    }

    func openSourceApp() {
        guard let s = source else { return }
        Self.launch(s)
    }

    static func launch(_ s: Source) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: s.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func send(_ command: String) {
        guard let s = source else { return }
        let src = "tell application \"\(s.rawValue)\" to \(command)"
        queue.async { [weak self] in
            _ = self?.osascript(src)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.poll() }
        }
    }

    // MARK: Polling

    private func isRunning(_ s: Source) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: s.bundleID).isEmpty
    }

    private func poll() {
        // Only talk to players that are already open, so we never launch them by accident.
        let candidates = [Source.spotify, .music].filter { isRunning($0) }
        debugLog("poll: running players = \(candidates.map { $0.rawValue })")
        if candidates.isEmpty { apply(nil); return }
        let preferred = source
        queue.async { [weak self] in
            guard let self = self else { return }
            var results: [(Source, TrackInfo)] = []
            for s in candidates {
                if let info = self.fetch(s) { results.append((s, info)) }
            }
            let pick = results.first(where: { $0.1.playing })
                ?? results.first(where: { $0.0 == preferred })
                ?? results.first
            DispatchQueue.main.async { self.apply(pick) }
        }
    }

    private func apply(_ pick: (Source, TrackInfo)?) {
        guard let pick = pick, !pick.1.title.isEmpty else {
            if source != nil {
                source = nil; title = ""; artist = ""; album = ""
                isPlaying = false; artwork = nil; accent = .white; trackKey = ""
            }
            if showActivity { showActivity = false }
            return
        }
        let (s, info) = pick

        let predicted = currentPosition()
        let stateChanged = info.playing != isPlaying
        if source != s { source = s }
        if title != info.title { title = info.title }
        if artist != info.artist { artist = info.artist }
        if album != info.album { album = info.album }
        if duration != info.duration { duration = info.duration }
        if stateChanged { isPlaying = info.playing }
        if stateChanged || abs(predicted - info.position) > 1.5 || (!info.playing && abs(position - info.position) > 0.05) {
            position = info.position
            positionDate = Date()
        }

        if info.playing { lastPlaying = Date() }
        let show = info.playing || Date().timeIntervalSince(lastPlaying) < 20
        if show != showActivity { showActivity = show }

        let key = "\(s.rawValue)|\(info.title)|\(info.artist)|\(info.album)"
        if key != trackKey {
            trackKey = key
            loadArtwork(s, url: info.artURL)
        }
    }

    private func fetch(_ s: Source) -> TrackInfo? {
        let src = s == .spotify ? Self.spotifyScript : Self.musicScript
        guard let out = osascript(src) else { return nil }
        let parts = out.components(separatedBy: "|~|")
        guard parts.count >= 7 else { return nil }
        func num(_ str: String) -> Double {
            Double(str.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? 0
        }
        var dur = num(parts[5])
        if s == .spotify { dur /= 1000 } // Spotify reports milliseconds
        return TrackInfo(playing: parts[0] == "playing",
                         title: parts[1], artist: parts[2], album: parts[3],
                         artURL: parts[4], duration: dur, position: num(parts[6]))
    }

    /// Runs AppleScript through /usr/bin/osascript (safe off the main thread). Call on `queue`.
    private func osascript(_ source: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"]
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        do { try p.run() } catch { return nil }

        input.fileHandleForWriting.write(Data(source.utf8))
        try? input.fileHandleForWriting.close()

        // Never let a frozen player hang the poller.
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if p.isRunning { p.terminate() } }

        let outData = output.fileHandleForReading.readDataToEndOfFile()
        let errData = errors.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        let errText = String(decoding: errData, as: UTF8.self)
        let outPreview = String(String(decoding: outData, as: UTF8.self).prefix(160))
        debugLog("osascript[\(source.prefix(28).replacingOccurrences(of: "\n", with: " "))] exit=\(p.terminationStatus) out=\(outPreview) err=\(errText.prefix(200))")
        let denied = errText.contains("-1743") || errText.contains("Not authorized")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if denied { if !self.needsPermission { self.needsPermission = true } }
            else if p.terminationStatus == 0, self.needsPermission { self.needsPermission = false }
        }
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// Turns osascript's `«data PNGf89504E47…»` output back into bytes.
    private static func decodeAppleScriptData(_ s: String) -> Data? {
        guard let start = s.range(of: "«data "),
              let end = s.range(of: "»", options: .backwards),
              start.upperBound < end.lowerBound else { return nil }
        let hex = s[start.upperBound..<end.lowerBound].dropFirst(4) // skip type code, e.g. "PNGf"
        var data = Data(capacity: hex.count / 2)
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard let byte = UInt8(hex[i..<j], radix: 16) else { return nil }
            data.append(byte)
            i = j
        }
        return data
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Artwork

    private func loadArtwork(_ s: Source, url: String) {
        let key = trackKey
        switch s {
        case .spotify:
            guard !url.isEmpty, let u = URL(string: url) else { setArtwork(nil, key: key); return }
            URLSession.shared.dataTask(with: u) { [weak self] data, _, _ in
                let img = data.flatMap { NSImage(data: $0) }
                DispatchQueue.main.async { self?.setArtwork(img, key: key) }
            }.resume()
        case .music:
            queue.async { [weak self] in
                let data = self?.osascript(Self.musicArtworkScript).flatMap { Self.decodeAppleScriptData($0) }
                let img = data.flatMap { NSImage(data: $0) }
                DispatchQueue.main.async { self?.setArtwork(img, key: key) }
            }
        }
    }

    private func setArtwork(_ img: NSImage?, key: String) {
        guard key == trackKey else { return }
        artwork = img
        accent = img?.accentColor.map { Color(nsColor: $0) } ?? .white
    }

    // MARK: Scripts

    private static let spotifyScript = """
    tell application "Spotify"
        try
            set playerStateText to player state as string
            if playerStateText is "stopped" then return "stopped"
            set theTrack to current track
            return playerStateText & "|~|" & (name of theTrack) & "|~|" & (artist of theTrack) & "|~|" & (album of theTrack) & "|~|" & (artwork url of theTrack) & "|~|" & ((duration of theTrack) as string) & "|~|" & ((player position) as string)
        on error
            return "error"
        end try
    end tell
    """

    private static let musicScript = """
    tell application "Music"
        try
            set playerStateText to player state as string
            if playerStateText is "stopped" then return "stopped"
            set theTrack to current track
            set trackLength to 0
            try
                set trackLength to duration of theTrack
            end try
            return playerStateText & "|~|" & (name of theTrack) & "|~|" & (artist of theTrack) & "|~|" & (album of theTrack) & "|~|" & "" & "|~|" & (trackLength as string) & "|~|" & ((player position) as string)
        on error
            return "error"
        end try
    end tell
    """

    private static let musicArtworkScript = """
    tell application "Music"
        try
            return raw data of artwork 1 of current track
        end try
    end tell
    """
}

// MARK: - Debug log (~/Library/Logs/DynamicIsland.log), repeated lines are skipped

private let logLock = NSLock()
private var lastLogLines: [String: String] = [:]

func debugLog(_ message: String) {
    let key = String(message.prefix(40))
    logLock.lock()
    defer { logLock.unlock() }
    guard lastLogLines[key] != message else { return }
    lastLogLines[key] = message
    let line = "\(Date()) \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DynamicIsland.log")
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
    } else {
        try? Data(line.utf8).write(to: url)
    }
}

extension NSImage {
    /// Average colour of the image, brightened so it reads well on black.
    var accentColor: NSColor? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return nil }
        let base = NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                           blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: min(1, s * 1.3), brightness: max(0.82, b), alpha: 1)
    }
}
