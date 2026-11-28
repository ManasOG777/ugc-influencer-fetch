import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shape

/// The MacBook notch silhouette: concave "ears" at the top, rounded corners at the bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let t = topRadius, b = bottomRadius
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                       control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
                       control: CGPoint(x: rect.minX + t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
                       control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Root

struct IslandRootView: View {
    @ObservedObject var model: IslandModel
    var body: some View {
        VStack(spacing: 0) {
            IslandView(model: model)
            Spacer(minLength: 0)
        }
        .frame(width: IslandMetrics.windowSize.width, height: IslandMetrics.windowSize.height, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let size = model.totalSize
        let shape = NotchShape(topRadius: model.topRadius, bottomRadius: model.bottomRadius)

        ZStack(alignment: .top) {
            shape.fill(Color.black)
            content
                .padding(.horizontal, model.topRadius)
                .frame(width: size.width, height: size.height, alignment: .top)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .shadow(color: Color.black.opacity(model.display == .expanded ? 0.5 : 0), radius: 18, y: 8)
        .contentShape(shape)
        .onTapGesture { if !model.isExpanded { model.expand() } }
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dropTargeted) { providers in
            model.shelf.add(providers)
        }
        .onChange(of: model.dropTargeted) { targeted in
            if targeted { model.expand(.shelf) }
        }
        .animation(IslandModel.spring, value: model.display)
        .animation(IslandModel.spring, value: size)
    }

    private var appear: AnyTransition {
        .opacity.combined(with: .scale(scale: 0.9, anchor: .top))
    }

    @ViewBuilder private var content: some View {
        switch model.display {
        case .idle:
            Color.clear
        case .compact:
            CompactView(model: model).transition(appear)
        case .transient:
            TransientView(model: model).transition(appear)
        case .expanded:
            ExpandedView(model: model).transition(appear)
        }
    }
}

// MARK: - Compact (live activity)

struct CompactView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let media = model.media
        let timer = model.timer
        let h = model.notchSize.height
        let slot = model.compactSide - 8

        HStack(spacing: 0) {
            Group {
                if media.showActivity {
                    ArtworkView(image: media.artwork, size: h - 12, radius: 6)
                } else if timer.isRunning {
                    Image(systemName: "timer")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.orange)
                }
            }
            .frame(width: slot, alignment: .leading)

            Spacer(minLength: 0)

            Group {
                if timer.isRunning {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(shortClock(timer.remaining(at: ctx.date)))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.orange)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                } else if media.showActivity {
                    Waveform(playing: media.isPlaying, color: media.accent)
                }
            }
            .frame(width: slot, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: h)
    }
}

// MARK: - Transient alerts

struct TransientView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: model.notchSize.height)
            row
                .padding(.horizontal, 20)
                .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var row: some View {
        switch model.transient {
        case .volume(let level, let muted)?:
            HStack(spacing: 10) {
                Image(systemName: volumeSymbol(level, muted))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 22)
                LevelBar(value: muted ? 0 : Double(level), tint: .white)
                Text(muted ? "Muted" : "\(Int((level * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            .foregroundColor(.white)
        case .charging(let p)?:
            StatusRow(icon: "battery.100.bolt", tint: .green, title: "Charging", value: "\(p)%")
        case .unplugged(let p)?:
            StatusRow(icon: model.battery.symbol, tint: .white, title: "On Battery", value: "\(p)%")
        case .lowBattery(let p)?:
            StatusRow(icon: "battery.25", tint: .red, title: "Low Battery", value: "\(p)%")
        case .timerDone?:
            StatusRow(icon: "timer", tint: .orange, title: "Timer Done", value: "00:00")
        case .filesAdded(let n)?:
            StatusRow(icon: "tray.and.arrow.down.fill", tint: .cyan, title: "Added to Shelf",
                      value: n == 1 ? "1 file" : "\(n) files")
        case nil:
            EmptyView()
        }
    }

    private func volumeSymbol(_ level: Float, _ muted: Bool) -> String {
        if muted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.33 { return "speaker.wave.1.fill" }
        if level < 0.66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(IslandTab.allCases) { t in
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.tab = t }
                        } label: {
                            Image(systemName: t.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(model.tab == t ? .white : Color.white.opacity(0.45))
                                .frame(width: 32, height: 22)
                                .background(Capsule().fill(Color.white.opacity(model.tab == t ? 0.16 : 0)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                Spacer(minLength: model.notchSize.width + 16)
                HeaderStatus(battery: model.battery)
            }
            .frame(height: model.notchSize.height)

            Group {
                switch model.tab {
                case .media: MediaPanel(media: model.media)
                case .timer: TimerPanel(timer: model.timer)
                case .shelf: ShelfPanel(shelf: model.shelf, targeted: model.dropTargeted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
}

struct HeaderStatus: View {
    @ObservedObject var battery: BatteryMonitor
    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.everyMinute) { ctx in
                Text(ctx.date, format: .dateTime.hour().minute())
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Color.white.opacity(0.85))
            if battery.hasBattery {
                HStack(spacing: 4) {
                    Text("\(battery.level)%")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                    Image(systemName: battery.symbol)
                        .font(.system(size: 14))
                }
                .foregroundColor(battery.isCharging ? .green : (battery.level <= 20 ? .red : .white))
            }
        }
    }
}

// MARK: Media panel

struct MediaPanel: View {
    @ObservedObject var media: MediaController

    var body: some View {
        if media.hasTrack {
            HStack(spacing: 16) {
                ArtworkView(image: media.artwork, size: 92, radius: 16)
                    .shadow(color: media.accent.opacity(0.35), radius: 14)
                    .onTapGesture { media.openSourceApp() }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(media.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(media.artist)
                                .font(.system(size: 12))
                                .foregroundColor(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Waveform(playing: media.isPlaying, color: media.accent)
                            .padding(.top, 2)
                    }

                    TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                        let cur = media.currentPosition(at: ctx.date)
                        HStack(spacing: 8) {
                            Text(mediaTime(cur))
                            ScrubBar(progress: media.duration > 0 ? cur / media.duration : 0,
                                     tint: media.accent) { frac in
                                media.seek(to: frac * media.duration)
                            }
                            Text("-" + mediaTime(max(0, media.duration - cur)))
                        }
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(Color.white.opacity(0.5))
                    }
                    .padding(.top, 4)

                    HStack(spacing: 30) {
                        Spacer()
                        IconButton(icon: "backward.fill", size: 17) { media.previous() }
                        IconButton(icon: media.isPlaying ? "pause.fill" : "play.fill", size: 26) { media.playPause() }
                        IconButton(icon: "forward.fill", size: 17) { media.next() }
                        Spacer()
                    }
                    .frame(height: 32)
                }
            }
        } else if media.needsPermission {
            VStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 24))
                    .foregroundColor(.orange)
                Text("Allow Dynamic Island to control Music / Spotify")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.75))
                Button("Open Automation Settings") { MediaController.openAutomationSettings() }
                    .buttonStyle(ChipStyle())
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.system(size: 26))
                    .foregroundColor(Color.white.opacity(0.35))
                Text("Nothing playing")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.6))
                HStack(spacing: 8) {
                    Button("Open Music") { MediaController.launch(.music) }
                    Button("Open Spotify") { MediaController.launch(.spotify) }
                }
                .buttonStyle(ChipStyle())
            }
        }
    }
}

// MARK: Timer panel

struct TimerPanel: View {
    @ObservedObject var timer: TimerController
    private let presets = [1, 3, 5, 10, 15, 25, 30, 60]

    var body: some View {
        if timer.isRunning {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let rem = timer.remaining(at: ctx.date)
                HStack(spacing: 22) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.12), lineWidth: 7)
                        Circle()
                            .trim(from: 0, to: CGFloat(timer.total > 0 ? rem / timer.total : 0))
                            .stroke(Color.orange, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.25), value: rem)
                        Image(systemName: "timer")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.orange)
                    }
                    .frame(width: 78, height: 78)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(formatClock(rem))
                            .font(.system(size: 38, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.orange)
                        HStack(spacing: 10) {
                            CircleButton(icon: timer.isPaused ? "play.fill" : "pause.fill", tint: .orange) {
                                if timer.isPaused { timer.resume() } else { timer.pause() }
                            }
                            CircleButton(icon: "goforward.60", tint: .white) { timer.add(60) }
                            CircleButton(icon: "xmark", tint: .white) { timer.cancel() }
                        }
                    }
                    Spacer()
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Start a timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.7))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(presets, id: \.self) { m in
                        Button {
                            timer.start(TimeInterval(m * 60))
                        } label: {
                            Text(m == 60 ? "1 hr" : "\(m) min")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.orange)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.orange.opacity(0.14)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
        }
    }
}

// MARK: Shelf panel

struct ShelfPanel: View {
    @ObservedObject var shelf: ShelfStore
    var targeted: Bool

    var body: some View {
        if shelf.items.isEmpty {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundColor(targeted ? .white : Color.white.opacity(0.25))
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(targeted ? 0.08 : 0)))
                .overlay(
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22))
                        Text(targeted ? "Release to add" : "Drop files here to keep them handy")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(Color.white.opacity(targeted ? 0.95 : 0.5))
                )
                .animation(.easeOut(duration: 0.15), value: targeted)
        } else {
            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.items, id: \.self) { url in
                            ShelfItemView(url: url, shelf: shelf)
                        }
                    }
                    .padding(.vertical, 4)
                }
                VStack(spacing: 10) {
                    CircleButton(icon: "antenna.radiowaves.left.and.right", tint: .blue, size: 34) { shelf.airDrop() }
                        .help("AirDrop all")
                    CircleButton(icon: "trash", tint: .white, size: 34) { shelf.clear() }
                        .help("Clear shelf")
                }
            }
        }
    }
}

struct ShelfItemView: View {
    let url: URL
    let shelf: ShelfStore

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 46, height: 46)
            Text(url.lastPathComponent)
                .font(.system(size: 10))
                .foregroundColor(Color.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 70)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .onTapGesture(count: 2) { shelf.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { shelf.open(url) }
            Button("Show in Finder") { shelf.reveal(url) }
            Divider()
            Button("Remove from Shelf") { shelf.remove(url) }
        }
        .help(url.path)
    }
}

// MARK: - Building blocks

struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var radius: CGFloat

    var body: some View {
        Group {
            if let image = image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.28), Color(white: 0.12)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.6))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct Waveform: View {
    var playing: Bool
    var color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let speed = 3.2 + Double(i) * 1.7
                    let h = playing ? 0.3 + 0.7 * abs(sin(t * speed + Double(i) * 1.3)) : 0.22
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: 15 * h)
                }
            }
            .frame(height: 15)
        }
    }
}

struct ScrubBar: View {
    var progress: Double
    var tint: Color
    var onSeek: (Double) -> Void
    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { geo in
            let p = CGFloat(min(max(dragValue ?? progress, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint).frame(width: p * geo.size.width)
            }
            .frame(height: dragValue == nil ? 5 : 8)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        dragValue = Double(min(max(0, v.location.x / max(geo.size.width, 1)), 1))
                    }
                    .onEnded { _ in
                        if let d = dragValue { onSeek(d) }
                        dragValue = nil
                    }
            )
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.15), value: dragValue == nil)
    }
}

struct LevelBar: View {
    var value: Double
    var tint: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(tint).frame(width: g.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.12), value: value)
    }
}

struct StatusRow: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(tint)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(tint)
        }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct ChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0.12)))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}

struct IconButton: View {
    let icon: String
    var size: CGFloat = 18
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size + 16, height: size + 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

struct CircleButton: View {
    let icon: String
    var tint: Color = .white
    var size: CGFloat = 32
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundColor(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(tint.opacity(0.18)))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - Formatting

func formatClock(_ t: TimeInterval) -> String {
    let s = Int(t.rounded(.up))
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}

func shortClock(_ t: TimeInterval) -> String {
    let s = Int(t.rounded(.up))
    if s >= 3600 { return "\(s / 3600)h\(String(format: "%02d", (s % 3600) / 60))" }
    return String(format: "%d:%02d", s / 60, s % 60)
}

func mediaTime(_ t: Double) -> String {
    let s = max(0, Int(t))
    return String(format: "%d:%02d", s / 60, s % 60)
}
