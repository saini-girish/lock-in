import SwiftUI
import AppKit
import ServiceManagement
import ApplicationServices
import CoreGraphics

// Only intercept mouse clicks on identified clock items, never keyboard input.
final class ClockBlocker {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var screenObserver: NSObjectProtocol?
    private var lastRecovery: TimeInterval = -.infinity
    var onFailure: ((String) -> Void)?
    private var rects: [CGRect] = []
    private var swallowed: Set<UInt32> = []
    var running: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } == true && !rects.isEmpty }
    func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
    // Quartz coordinates match CGEvent.location, including secondary displays.
    private func discover() {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return }
        let width = Double(UserDefaults.standard.object(forKey: "clockBlockWidth") as? Int ?? 200)
        let height = max(38.0, NSStatusBar.system.thickness + 8)
        rects = ids.prefix(Int(count)).map { id in
            let b = CGDisplayBounds(id)
            return CGRect(x: b.maxX - width, y: b.minY, width: width, height: height)
        }
    }
    func updateRegion() { if tap != nil { discover() } }
    func start() -> String? {
        stop()
        guard AXIsProcessTrusted() else { requestPermission(); return "Grant Lock-in Accessibility access, then start again." }
        discover()
        guard !rects.isEmpty else { return "Could not locate an active display." }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, info in
            guard let info = info else { return Unmanaged.passUnretained(event) }
            let blocker = Unmanaged<ClockBlocker>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                blocker.swallowed.removeAll(keepingCapacity: true)
                let t = ProcessInfo.processInfo.systemUptime
                // Recover from a transient timeout, but never spin in a re-enable loop.
                if type == .tapDisabledByTimeout, t - blocker.lastRecovery >= 30, let p = blocker.tap {
                    blocker.lastRecovery = t
                    CGEvent.tapEnable(tap: p, enable: true)
                } else {
                    DispatchQueue.main.async { [weak blocker] in
                        blocker?.onFailure?("Clock blocking was interrupted. Use Restore clock blocker to retry.")
                    }
                }
                return nil
            }
            let button = UInt32(clamping: event.getIntegerValueField(.mouseEventButtonNumber))
            if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
                if blocker.rects.contains(where: { $0.contains(event.location) }) { blocker.swallowed.insert(button); return nil }
            } else if blocker.swallowed.remove(button) != nil { return nil }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return "Mouse blocking permission unavailable. Check Accessibility and Input Monitoring." }
        tap = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        if let source = source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        CGEvent.tapEnable(tap: port, enable: true)
        lastRecovery = -.infinity
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.updateRegion() }
        return nil
    }
    func stop() {
        if let screenObserver = screenObserver { NotificationCenter.default.removeObserver(screenObserver) }; screenObserver = nil
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; rects = []; swallowed = []
    }
    deinit { stop() }
}

struct Session: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var seconds: Double { max(0, end.timeIntervalSince(start)) }
}

final class Model: ObservableObject {
    @Published var blockWidth = UserDefaults.standard.object(forKey: "clockBlockWidth") as? Int ?? 200
    func setBlockWidth(_ width: Int) { blockWidth = width; defaults.set(width, forKey: "clockBlockWidth"); blocker.updateRegion() }
    @Published var minutes = 60
    @Published var mode = "Timer"
    @Published var start: Date?
    @Published var deadline: Date?
    @Published var now = Date()
    @Published var showMenuTime = UserDefaults.standard.bool(forKey: "showMenuTime")
    var onStatusChange: (() -> Void)?
    private var menuTicker: Timer?
    private var deadlineTimer: Timer?
    private var panelVisible = false
    private var historyTotals: [DateInterval: Double] = [:]
    private var wakeObserver: NSObjectProtocol?
    private var clockObserver: NSObjectProtocol?
    @Published var busy = false
    @Published var message = ""
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var history: [Session] = []
    private var ticker: Timer?
    private let blocker = ClockBlocker()
    var clockBlocked: Bool { blocker.running }
    func grantAccess() { blocker.requestPermission() }
    private let defaults = UserDefaults.standard
    init() {
        if let data = defaults.data(forKey: "history"), let decoded = try? JSONDecoder().decode([Session].self, from: data) { history = decoded }
        start = defaults.object(forKey: "start") as? Date
        deadline = defaults.object(forKey: "deadline") as? Date
        if start != nil && deadline == nil { mode = "Stopwatch" }
        blocker.onFailure = { [weak self] error in self?.message = error }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.reconcile() }
        clockObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name.NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in self?.reconcile() }
        if start != nil, deadline.map({ $0 > Date() }) ?? true { message = blocker.start() ?? "Resumed session. Check Do Not Disturb in Control Centre." }
        reconcile()
    }
    var active: Bool { start != nil }
    var elapsed: Double { start.map { max(0, now.timeIntervalSince($0)) } ?? 0 }
    var clock: String { format(deadline.map { max(0, ceil($0.timeIntervalSince(now))) } ?? elapsed) }
    func format(_ seconds: Double) -> String { let n = Int(max(0, seconds)); return String(format: "%02d:%02d:%02d", n/3600, n/60%60, n%60) }
    // Wall-clock timestamps are authoritative; no background one-second countdown.
    func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        if visible { historyTotals.removeAll(keepingCapacity: true); now = Date() }
        configureTimers()
    }
    func setShowMenuTime(_ enabled: Bool) {
        showMenuTime = enabled
        defaults.set(enabled, forKey: "showMenuTime")
        configureTimers()
    }
    var menuClock: String {
        let t = Date()
        let n = Int(max(0, deadline.map { ceil($0.timeIntervalSince(t) / 60) } ?? floor(t.timeIntervalSince(start ?? t) / 60)))
        return String(format: "%d:%02d", n/60, n%60)
    }
    func reconcile() {
        if panelVisible { now = Date() }
        if let d = deadline, Date() >= d, !busy { stop(at: d); return }
        configureTimers()
    }
    private func configureTimers() {
        ticker?.invalidate(); ticker = nil
        menuTicker?.invalidate(); menuTicker = nil
        deadlineTimer?.invalidate(); deadlineTimer = nil
        if active && !busy {
            if panelVisible {
                let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.now = Date() }
                t.tolerance = 0.1; ticker = t; RunLoop.main.add(t, forMode: .common)
            }
            if showMenuTime {
                let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.onStatusChange?() }
                t.tolerance = 3; menuTicker = t; RunLoop.main.add(t, forMode: .common)
            }
            if let d = deadline {
                let t = Timer(fire: max(d, Date()), interval: 0, repeats: false) { [weak self] _ in self?.reconcile() }
                deadlineTimer = t; RunLoop.main.add(t, forMode: .common)
            }
        }
        onStatusChange?()
    }
    func restoreBlocker() {
        guard active, !busy else { return }
        message = blocker.start() ?? "Clock blocker restored."
    }
    func shortcut(_ name: String, completion: @escaping (Bool) -> Void) {
        busy = true; message = ""; configureTimers()
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["run", name]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            var ok = false
            do { try p.run(); p.waitUntilExit(); ok = p.terminationStatus == 0 } catch {}
            let result = ok
            DispatchQueue.main.async { self.busy = false; completion(result); self.configureTimers() }
        }
    }
    func begin() {
        guard !busy, !active else { return }
        if let error = blocker.start() { message = error; return }
        shortcut("Lock-in DND On") { ok in
            guard ok else { self.blocker.stop(); self.message = "Could not enable Do Not Disturb. Check Lock-in DND On in Shortcuts."; return }
            self.now = Date(); self.start = self.now
            self.deadline = self.mode == "Timer" ? self.now.addingTimeInterval(Double(self.minutes * 60)) : nil
            self.defaults.set(self.start, forKey: "start"); self.defaults.set(self.deadline, forKey: "deadline")
        }
    }
    func stop(at end: Date = Date()) {
        guard let began = start, !busy else { return }
        blocker.stop()
        shortcut("Lock-in DND Off") { ok in
            guard ok else { self.message = "Could not disable Do Not Disturb. Clock unblocked; retry End session or use Control Centre."; self.deadline = nil; self.defaults.removeObject(forKey: "deadline"); return }
            self.history.append(Session(start: began, end: max(began, end)))
            self.historyTotals.removeAll(keepingCapacity: true)
            self.now = Date()
            self.defaults.set(try? JSONEncoder().encode(self.history), forKey: "history")
            self.start = nil; self.deadline = nil
            self.defaults.removeObject(forKey: "start"); self.defaults.removeObject(forKey: "deadline")
        }
    }
    func total(_ interval: DateInterval) -> Double {
        let completed: Double
        if let cached = historyTotals[interval] { completed = cached }
        else {
            completed = history.reduce(0) { $0 + max(0, min($1.end, interval.end).timeIntervalSince(max($1.start, interval.start))) }
            historyTotals[interval] = completed
        }
        guard let s = start else { return completed }
        return completed + max(0, min(min(now, deadline ?? now), interval.end).timeIntervalSince(max(s, interval.start)))
    }
    func setLogin(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { message = "Login item: \(error.localizedDescription)" }
        login = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval { message = "Approve Lock-in in System Settings → General → Login Items." }
    }
}

struct Panel: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Image(systemName: m.active ? "lock.fill" : "lock.open").font(.title2); Text("Lock-in").font(.title2.bold()); Text("v1.5").font(.caption2).foregroundStyle(.secondary); Spacer(); Text(m.active ? "ACTIVE" : "READY").font(.caption.bold()).foregroundStyle(m.active ? Color.green : Color.secondary) }
            Picker("Mode", selection: $m.mode) { Text("Timer").tag("Timer"); Text("Stopwatch").tag("Stopwatch") }.pickerStyle(.segmented).disabled(m.active || m.busy)
            if !m.active && m.mode == "Timer" { Stepper("\(m.minutes) minutes", value: $m.minutes, in: 1...720).disabled(m.busy); HStack { ForEach([30,60,90,120,180], id: \.self) { n in Button(n == 30 ? "30m" : n == 90 ? "1.5h" : "\(n/60)h") { m.minutes = n }.disabled(m.busy) } } }
            Text(m.active ? m.clock : (m.mode == "Timer" ? m.format(Double(m.minutes*60)) : "00:00:00")).font(.system(size: 38, weight: .medium, design: .monospaced)).frame(maxWidth: .infinity)
            Button { if m.active { m.stop() } else { m.begin() } } label: { Text(m.busy ? "Working…" : m.active ? "End session" : "Start Lock-in").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).disabled(m.busy)
            if m.active { Text(m.clockBlocked ? "Clock clicks blocked • DND requested" : "Clock not blocked — check permissions or menu bar").font(.caption).foregroundStyle(m.clockBlocked ? Color.secondary : Color.orange) }
            if m.active && !m.clockBlocked { Button("Restore clock blocker") { m.restoreBlocker() }.disabled(m.busy) }
            Divider()
            Text("Study statistics").font(.headline)
            HStack { metric("Today", m.total(Calendar.current.dateInterval(of: .day, for: m.now)!)); Spacer(); metric("This week", m.total(Calendar.current.dateInterval(of: .weekOfYear, for: m.now)!)) }
            Text("\(m.history.count) completed sessions").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<7, id: \.self) { i in
                    let d = Calendar.current.date(byAdding: .day, value: i-6, to: m.now)!
                    let s = m.total(Calendar.current.dateInterval(of: .day, for: d)!)
                    VStack { RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.8)).frame(height: max(2, min(58, s/3600*12))); Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2) }.frame(maxWidth: .infinity).help(m.format(s))
                }
            }.frame(height: 76, alignment: .bottom)
            Divider()
            Toggle("Show minutes in menu bar", isOn: Binding(get: { m.showMenuTime }, set: { m.setShowMenuTime($0) }))
            Toggle("Launch at login", isOn: Binding(get: { m.login }, set: { m.setLogin($0) }))
            if !m.message.isEmpty { Text(m.message).font(.caption).foregroundStyle(.orange) }
            Stepper("Clock block width: \(m.blockWidth) pt", value: Binding(get: { m.blockWidth }, set: { m.setBlockWidth($0) }), in: 100...400, step: 20).font(.caption)
            Button("Grant Accessibility access") { m.grantAccess() }.buttonStyle(.borderless)
            HStack { Button("Focus settings") { if let url = URL(string: "x-apple.systempreferences:com.apple.Focus") { NSWorkspace.shared.open(url) } }; Spacer(); Button("Quit") { NSApplication.shared.terminate(nil) }.disabled(m.active || m.busy) }.buttonStyle(.borderless)
        }.padding(16).frame(width: 330)
    }
    func metric(_ label: String, _ seconds: Double) -> some View { VStack(alignment: .leading) { Text(label).font(.caption).foregroundStyle(.secondary); Text(m.format(seconds)).font(.system(.title3, design: .monospaced)) } }
}

// Native status item is static when the panel is closed (unless minute display is enabled).
private final class LockInWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: Model!
    private var item: NSStatusItem!
    private var panel: LockInWindow?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?
    private var displayObserver: NSObjectProtocol?
    private var lastActive: Bool?
    private var lastTitle: String?
    func applicationDidFinishLaunching(_ notification: Notification) {
        model = Model()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
        }
        model.onStatusChange = { [weak self] in self?.updateStatus() }
        updateStatus()
    }
    private func updateStatus() {
        guard let button = item?.button else { return }
        let active = model.active
        let title = active && model.showMenuTime ? model.menuClock : ""
        if lastActive != active {
            let image = NSImage(systemSymbolName: active ? "lock.fill" : "lock.open", accessibilityDescription: active ? "Lock-in active" : "Lock-in ready")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.toolTip = active ? "Lock-in active" : "Lock-in ready"
            lastActive = active
        }
        if title != lastTitle { button.title = title; lastTitle = title }
    }
    // AppKit screen coordinates have their origin at the bottom-left.
    // Clamp the complete panel to the screen containing the status button.
    private func panelFrame(for button: NSStatusBarButton) -> NSRect? {
        guard let window = button.window else { return nil }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }) ?? window.screen ?? NSScreen.main else { return nil }
        let safe = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let top = min(safe.maxY, anchor.minY - 6)
        let available = top - safe.minY
        guard safe.width > 0, safe.height > 0 else { return nil }
        let width = min(350, safe.width)
        let height = min(590, available >= 160 ? available : safe.height)
        let x = min(max(anchor.midX - width / 2, safe.minX), safe.maxX - width)
        let y = min(max(top - height, safe.minY), safe.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }
    @objc private func togglePanel(_ sender: Any?) {
        if panel != nil { closePanel(); return }
        guard let button = item.button, let frame = panelFrame(for: button) else { return }
        let window = LockInWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.level = .popUpMenu
        window.hasShadow = true
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        model.setPanelVisible(true)
        window.contentViewController = NSHostingController(rootView: ScrollView(.vertical) { Panel(m: model) }.frame(maxWidth: .infinity, maxHeight: .infinity))
        window.setFrame(frame, display: true)
        panel = window
        window.makeKeyAndOrderFront(nil)
        // Observe only clicks while the panel is visible; no polling or mouse-move events.
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.closePanel()
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if let self = self, let panel = self.panel, event.window !== panel, event.window !== self.item.button?.window {
                self.closePanel()
            }
            return event
        }
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, let button = self.item.button, let frame = self.panelFrame(for: button) else { self?.closePanel(); return }
            self.panel?.setFrame(frame, display: true)
        }
    }
    private func closePanel() {
        guard let window = panel else { return }
        if let monitor = localClickMonitor { NSEvent.removeMonitor(monitor); localClickMonitor = nil }
        if let monitor = globalClickMonitor { NSEvent.removeMonitor(monitor); globalClickMonitor = nil }
        if let observer = displayObserver { NotificationCenter.default.removeObserver(observer); displayObserver = nil }
        panel = nil
        model.setPanelVisible(false)
        window.orderOut(nil)
        window.contentViewController = nil
        window.close()
    }
}

@main struct LockInApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
