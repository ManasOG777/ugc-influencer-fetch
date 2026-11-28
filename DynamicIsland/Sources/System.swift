import AppKit
import IOKit.ps
import CoreAudio
import AudioToolbox
import UniformTypeIdentifiers

// MARK: - Battery

final class BatteryMonitor: ObservableObject {
    @Published private(set) var level = 100
    @Published private(set) var isCharging = false
    @Published private(set) var isPluggedIn = false
    @Published private(set) var hasBattery = false

    var onEvent: ((Transient) -> Void)?

    private var timer: Timer?
    private var first = true
    private var warnedLow = false

    func start() {
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.read() }
    }

    var symbol: String {
        if isCharging || (isPluggedIn && level >= 100) { return "battery.100.bolt" }
        switch level {
        case 88...: return "battery.100"
        case 63..<88: return "battery.75"
        case 38..<63: return "battery.50"
        case 13..<38: return "battery.25"
        default: return "battery.0"
        }
    }

    private func read() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() else { return }
        for ps in list as Array {
            guard let raw = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue(),
                  let d = raw as NSDictionary as? [String: Any],
                  (d["Type"] as? String) == "InternalBattery" else { continue }

            let cur = d["Current Capacity"] as? Int ?? 0
            let max = d["Max Capacity"] as? Int ?? 100
            let pct = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            let plugged = (d["Power Source State"] as? String) == "AC Power"
            let charging = d["Is Charging"] as? Bool ?? false

            if !first {
                if plugged && !isPluggedIn { onEvent?(.charging(pct)) }
                if !plugged && isPluggedIn { onEvent?(.unplugged(pct)) }
            }
            if !plugged && pct <= 20 && !warnedLow {
                warnedLow = true
                onEvent?(.lowBattery(pct))
            }
            if plugged || pct > 25 { warnedLow = false }

            if !hasBattery { hasBattery = true }
            if level != pct { level = pct }
            if isPluggedIn != plugged { isPluggedIn = plugged }
            if isCharging != charging { isCharging = charging }
            first = false
            return
        }
    }
}

// MARK: - Volume

final class VolumeMonitor {
    var onChange: ((Float, Bool) -> Void)?

    private var timer: Timer?
    private var lastDevice: AudioDeviceID = 0
    private var last: (Float, Bool)?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.poll() }
    }

    private func defaultOutputDevice() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return status == noErr ? id : nil
    }

    private func poll() {
        guard let dev = defaultOutputDevice() else { return }

        var vol = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var vAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                               mScope: kAudioDevicePropertyScopeOutput,
                                               mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &vAddr, 0, nil, &size, &vol) == noErr else { return }

        var mute = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        var mAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                               mScope: kAudioDevicePropertyScopeOutput,
                                               mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectGetPropertyData(dev, &mAddr, 0, nil, &size, &mute)

        let current = (Float(vol), mute != 0)
        defer { last = current; lastDevice = dev }

        // Don't pop the HUD on launch or when switching outputs (e.g. AirPods connecting).
        guard dev == lastDevice, let prev = last else { return }
        if abs(prev.0 - current.0) > 0.001 || prev.1 != current.1 {
            onChange?(current.0, current.1)
        }
    }
}

// MARK: - Timer

final class TimerController: ObservableObject {
    @Published private(set) var endDate: Date?
    @Published private(set) var pausedRemaining: TimeInterval?
    @Published private(set) var total: TimeInterval = 0

    var onFinish: (() -> Void)?
    private var tick: Timer?

    var isRunning: Bool { endDate != nil || pausedRemaining != nil }
    var isPaused: Bool { pausedRemaining != nil }

    func remaining(at now: Date = Date()) -> TimeInterval {
        if let p = pausedRemaining { return p }
        guard let e = endDate else { return 0 }
        return max(0, e.timeIntervalSince(now))
    }

    func start(_ seconds: TimeInterval) {
        total = seconds
        pausedRemaining = nil
        endDate = Date().addingTimeInterval(seconds)
        schedule()
    }

    func pause() {
        guard let e = endDate else { return }
        pausedRemaining = max(0, e.timeIntervalSinceNow)
        endDate = nil
        tick?.invalidate()
    }

    func resume() {
        guard let p = pausedRemaining else { return }
        pausedRemaining = nil
        endDate = Date().addingTimeInterval(p)
        schedule()
    }

    func add(_ seconds: TimeInterval) {
        if let e = endDate { endDate = e.addingTimeInterval(seconds); total += seconds }
        else if let p = pausedRemaining { pausedRemaining = p + seconds; total += seconds }
    }

    func cancel() {
        endDate = nil
        pausedRemaining = nil
        tick?.invalidate()
    }

    private func schedule() {
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, let e = self.endDate, e <= Date() else { return }
            self.cancel()
            self.onFinish?()
        }
    }
}

// MARK: - File shelf

final class ShelfStore: ObservableObject {
    @Published private(set) var items: [URL] = []
    var onAdded: ((Int) -> Void)?

    func add(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        var found: [URL] = []
        let lock = NSLock()
        for p in fileProviders {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let u = item as? URL { url = u }
                if let u = url { lock.lock(); found.append(u); lock.unlock() }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            let new = found.filter { !self.items.contains($0) }
            guard !new.isEmpty else { return }
            self.items.append(contentsOf: new)
            self.onAdded?(new.count)
        }
        return true
    }

    func remove(_ url: URL) { items.removeAll { $0 == url } }
    func clear() { items.removeAll() }

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func airDrop() {
        guard !items.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: items)
    }
}
