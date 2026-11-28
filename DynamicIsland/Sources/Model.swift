import AppKit
import SwiftUI
import Combine

enum IslandTab: String, CaseIterable, Identifiable {
    case media, timer, shelf
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .media: return "music.note"
        case .timer: return "timer"
        case .shelf: return "tray.full.fill"
        }
    }
}

/// Short-lived "live activity" alerts, like the iPhone's charging / silent-mode pops.
enum Transient: Equatable {
    case volume(level: Float, muted: Bool)
    case charging(Int)
    case unplugged(Int)
    case lowBattery(Int)
    case timerDone
    case filesAdded(Int)
}

enum IslandDisplay: Equatable { case idle, compact, transient, expanded }

final class IslandModel: ObservableObject {
    @Published var isExpanded = false
    @Published var isHovering = false
    @Published var tab: IslandTab = .media
    @Published var transient: Transient?
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var hasNotch = false
    @Published var dropTargeted = false

    let media = MediaController()
    let timer = TimerController()
    let battery = BatteryMonitor()
    let volume = VolumeMonitor()
    let shelf = ShelfStore()

    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.78)

    private var transientWork: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()

    init() {
        media.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        timer.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        battery.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        shelf.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)

        battery.onEvent = { [weak self] event in self?.flash(event, for: 3) }
        volume.onChange = { [weak self] level, muted in
            self?.flash(.volume(level: level, muted: muted), for: 1.6)
        }
        timer.onFinish = { [weak self] in
            NSSound(named: "Glass")?.play()
            self?.flash(.timerDone, for: 5)
        }
        shelf.onAdded = { [weak self] count in
            guard let self = self, !self.isExpanded else { return }
            self.flash(.filesAdded(count), for: 2)
        }
    }

    func start() {
        media.start()
        battery.start()
        volume.start()
    }

    // MARK: Layout

    var display: IslandDisplay {
        if isExpanded { return .expanded }
        if transient != nil { return .transient }
        if timer.isRunning || media.showActivity { return .compact }
        return .idle
    }

    var compactSide: CGFloat { notchSize.height + 14 }

    /// Size of the island body (without the small concave "ears" at the top corners).
    var bodySize: CGSize {
        let n = notchSize
        switch display {
        case .expanded:
            return CGSize(width: max(n.width + 340, 580), height: n.height + 150)
        case .transient:
            return CGSize(width: n.width + 150, height: n.height + 40)
        case .compact:
            let w = n.width + compactSide * 2
            return isHovering ? CGSize(width: w + 12, height: n.height + 3) : CGSize(width: w, height: n.height)
        case .idle:
            return isHovering ? CGSize(width: n.width + 16, height: n.height + 4) : n
        }
    }

    var topRadius: CGFloat { display == .expanded ? 14 : 6 }

    var bottomRadius: CGFloat {
        switch display {
        case .expanded: return 30
        case .transient: return 20
        default: return min(12, notchSize.height / 2.6)
        }
    }

    var totalSize: CGSize {
        CGSize(width: bodySize.width + topRadius * 2, height: bodySize.height)
    }

    // MARK: Actions

    func expand(_ tab: IslandTab? = nil) {
        if let tab = tab {
            self.tab = tab
        } else if !isExpanded {
            if timer.isRunning && !media.isPlaying { self.tab = .timer }
            else if media.showActivity { self.tab = .media }
        }
        guard !isExpanded || transient != nil else { return }
        withAnimation(Self.spring) {
            isExpanded = true
            transient = nil
        }
    }

    func collapse() {
        guard isExpanded else { return }
        withAnimation(Self.spring) { isExpanded = false }
    }

    func setHover(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        withAnimation(Self.spring) { isHovering = hovering }
    }

    func flash(_ t: Transient, for seconds: Double) {
        DispatchQueue.main.async {
            if self.isExpanded && t != .timerDone { return }
            withAnimation(Self.spring) { self.transient = t }
            self.transientWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                withAnimation(Self.spring) { self?.transient = nil }
            }
            self.transientWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }
}
