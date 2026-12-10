import Foundation
import IOKit.ps

/// Where the Mac is getting its power, as far as a download lasting hours has to care.
///
/// The app cannot stop the machine sleeping -- closing the lid sleeps it whatever any
/// app asserts, and a flat battery sleeps it harder. `DownloadGate` makes a run survive
/// that; this is how the app says it beforehand, while there is still something the
/// person can do about it.
enum PowerState: Equatable {
    /// On the adapter, or a desktop with no battery at all. Nothing to say either way.
    case wired
    /// `minutesRemaining` is nil while IOKit is still working the figure out, which it
    /// is for a minute after unplugging and after any sharp change in load -- such as
    /// starting a download.
    case battery(percent: Int, minutesRemaining: Int?)

    var isBattery: Bool {
        if case .battery = self { return true }
        return false
    }

    /// Short enough for the status bar, which already carries the path and the space.
    var shortLine: String {
        guard case let .battery(percent, minutes) = self else { return "" }
        guard let minutes, minutes > 0 else { return "on battery · \(percent)%" }
        let hours = minutes / 60
        let rest = minutes % 60
        let left = hours > 0 ? "\(hours)h \(rest)m" : "\(rest)m"
        return "on battery · \(percent)% · about \(left) left"
    }

    /// Orange is for a run that is going to be interrupted, not for being unplugged.
    /// Under an hour of charge, or under a fifth of it, is the point where saying so
    /// earns the colour.
    var isPressing: Bool {
        guard case let .battery(percent, minutes) = self else { return false }
        if let minutes, minutes <= 60 { return true }
        return percent <= 20
    }

    /// For the run log, where "on battery" is the explanation for a gap at 03:00.
    var logLine: String {
        isBattery ? shortLine : "on the power adapter"
    }
}

/// Reads a state out of what IOKit reports, kept apart from IOKit so the cases that
/// matter can be asserted without unplugging a laptop.
///
/// A desktop is the case worth the care: a Mac mini reports no battery source at all,
/// and warning someone about running on battery on a machine that cannot is worse than
/// saying nothing.
func powerState(sources: [[String: Any]]) -> PowerState {
    let battery = sources.first {
        $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            && $0[kIOPSIsPresentKey] as? Bool != false
    }
    guard let battery,
          battery[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
    else { return .wired }

    let current = battery[kIOPSCurrentCapacityKey] as? Int ?? 0
    let capacity = battery[kIOPSMaxCapacityKey] as? Int ?? 100
    let percent = capacity > 0
        ? min(100, max(0, Int((Double(current) / Double(capacity) * 100).rounded())))
        : 0
    let minutes = battery[kIOPSTimeToEmptyKey] as? Int ?? -1
    return .battery(percent: percent, minutesRemaining: minutes > 0 ? minutes : nil)
}

/// The power state right now. Safe to call from anywhere, including mid-download.
func currentPowerState() -> PowerState {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
    else { return .wired }

    let sources = list.compactMap {
        IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]
    }
    return powerState(sources: sources)
}

/// Keeps `state` current for the life of the window.
///
/// Event-driven rather than polled: IOKit posts the moment the adapter comes or goes,
/// and a download runs for hours, which is a long time to ask a timer about something
/// that announces itself. One instance for the app, so there is nothing to tear down --
/// a `deinit` on a main-actor class cannot touch main-actor state anyway.
@MainActor
final class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()

    @Published private(set) var state: PowerState = .wired
    /// Low Power Mode throttles background work, which is what a download is as far as
    /// the system is concerned. Worth saying; not worth refusing to run over.
    @Published private(set) var lowPowerMode = false

    private init() {
        refresh()

        // A C callback cannot capture, so the instance travels as the context pointer.
        // Unretained: `shared` outlives the run loop it is registered on.
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            // Hopped rather than assumed: the source is on the main run loop, but
            // assuming it and being wrong traps, and this is not a hot path.
            Task { @MainActor in monitor.refresh() }
        }
        if let source = IOPSNotificationCreateRunLoopSource(
            callback, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }

        NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        state = currentPowerState()
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}
