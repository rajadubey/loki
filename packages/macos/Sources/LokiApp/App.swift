import AppKit
import Carbon.HIToolbox
import LokiCore
import SwiftUI

@main
enum Main {
    @MainActor static var delegate: AppDelegate?  // NSApplication.delegate is weak

    @MainActor static func main() {
        let app = NSApplication.shared
        delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    let model = AppModel()
    let settingsUI = SettingsUI()
    let panelUI = PanelUI()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    var settingsWindow: NSWindow?
    var hotKey: EventHotKeyRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        popover.behavior = .transient
        popover.delegate = self
        item.button?.target = self
        item.button?.action = #selector(toggle)
        model.onChange = { [weak self] in self?.updateTitle() }
        model.openSettings = { [weak self] tab in self?.showSettings(tab) }
        model.editMachine = { [weak self] name in
            self?.showSettings(.machines)
            self?.settingsUI.machines.select(name)
        }
        model.makeDataFolderPrivate()
        model.reload()
        model.startLoop()
        model.startUpdateChecks()
        registerHotKey()
        Task {
            await model.refreshSetup()
            // First launch on a new Mac: walk the user through what's missing.
            if model.setupNeedsAttention || model.machines.isEmpty { showSettings(.setup) }
        }
    }

    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        showPanel()
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// The panel's views exist only while it shows: built here, dropped in popoverDidClose. A closed
    /// panel then costs no memory, and nothing in it (a timer, an observed value) can keep redrawing.
    private func showPanel() {
        guard let button = item.button else { return }
        let host = NSHostingController(rootView: PanelView(model: model, ui: panelUI))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        model.panelOpened()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.panelOpen = false
    }

    func showSettings(_ tab: SettingsTab) {
        popover.performClose(nil)
        settingsUI.tab = tab
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, ui: settingsUI)))
            window.title = "Loki Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 720, height: 520))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        if tab == .machines && !settingsUI.machines.hasChanges { settingsUI.machines.load(model.machineFile) }
        // A menu bar app has no Dock icon; show one while a window is open so it can be found with ⌘Tab.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Released rather than kept hidden, like the panel. Its state, unsaved machine edits included,
        // is in settingsUI, so reopening carries on. After the close: not while AppKit is inside it.
        Task { settingsWindow = nil }
    }

    /// "● aws_machine 7/8": green all up, orange some slow/down, red all down, gray idle.
    /// The dot eases to a new colour and pulses while connecting, syncing and the like.
    func updateTitle() {
        var dot = NSColor.systemGray
        var text = " Loki"
        if let name = model.active, let machine = model.activeMachine {
            let c = model.counts
            let up = c.up + c.slow
            let total = machine.ports.count
            if !model.status.isEmpty {
                dot = up == 0 && total > 0 ? .systemRed : (c.down > 0 || c.slow > 0) ? .systemOrange : .systemGreen
            }
            let short = name.count > 16 ? String(name.prefix(15)) + "…" : name
            text = " \(short) \(model.status.isEmpty ? "…" : "\(up)/\(total)")"
        }
        if model.setupNeedsAttention { dot = .systemRed }
        targetDot = dot
        titleText = text
        if model.busy != nil || shownDot.map({ !Self.same($0, dot) }) == true {
            animate()
        } else {
            shownDot = dot
            drawTitle(alpha: 1)
        }
    }

    private var shownDot: NSColor?
    private var targetDot = NSColor.systemGray
    private var titleText = " Loki"
    private var shownKey = ""
    private var animation: Timer?
    private var pulseStart = Date()

    /// ~30 fps, only while the colour changes or something runs; stops itself, so an idle menu bar costs nothing.
    private func animate() {
        guard animation == nil else { return }
        pulseStart = Date()
        animation = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        let from = shownDot ?? targetDot
        var next = from.usingColorSpace(.sRGB)?.blended(withFraction: 0.18, of: targetDot.usingColorSpace(.sRGB) ?? targetDot) ?? targetDot
        if Self.same(next, targetDot) { next = targetDot }
        shownDot = next
        let busy = model.busy != nil
        if !busy && next == targetDot {
            animation?.invalidate()
            animation = nil
        }
        // 1.2 s breathing cycle between 30% and 100%
        let phase = Date().timeIntervalSince(pulseStart) * 2 * .pi / 1.2
        drawTitle(alpha: busy ? 0.3 + 0.35 * (1 + cos(phase)) : 1)
    }

    private func drawTitle(alpha: CGFloat) {
        let dot = (shownDot ?? targetDot).withAlphaComponent(alpha)
        let spark = model.menuBarTrend && model.active != nil ? Array(model.trend.suffix(20)) : []
        // Every check ends here; setting the same title again would still make the menu bar redraw
        let key = "\(dot)|\(titleText)|\(spark)"
        guard key != shownKey else { return }
        shownKey = key
        let title = NSMutableAttributedString(string: "●", attributes: [.foregroundColor: dot, .font: NSFont.systemFont(ofSize: 11)])
        title.append(NSAttributedString(string: titleText, attributes: [.font: NSFont.menuBarFont(ofSize: 0)]))
        if spark.count > 1 {
            let attachment = NSTextAttachment()
            attachment.image = Self.sparkline(spark)
            attachment.bounds = CGRect(x: 0, y: -1, width: 26, height: 12)
            title.append(NSAttributedString(string: " "))
            title.append(NSAttributedString(attachment: attachment))
        }
        item.button?.attributedTitle = title
        item.button?.setAccessibilityLabel("Loki: \(titleText.trimmingCharacters(in: .whitespaces))")
    }

    /// Share of services up per check as a small line with a soft fill: green when the last check was all up.
    private static func sparkline(_ values: [Double]) -> NSImage {
        NSImage(size: NSSize(width: 26, height: 12), flipped: false) { rect in
            let step = rect.width / CGFloat(values.count - 1)
            let points = values.enumerated().map { NSPoint(x: CGFloat($0.offset) * step, y: 1.5 + CGFloat($0.element) * (rect.height - 3)) }
            let line = NSBezierPath()
            line.move(to: points[0])
            points.dropFirst().forEach { line.line(to: $0) }
            let color: NSColor = values.last == 1 ? .systemGreen : values.last == 0 ? .systemRed : .systemOrange
            let fill = line.copy() as! NSBezierPath
            fill.line(to: NSPoint(x: rect.maxX, y: 0))
            fill.line(to: NSPoint(x: 0, y: 0))
            color.withAlphaComponent(0.25).setFill()
            fill.fill()
            line.lineWidth = 1.2
            line.lineJoinStyle = .round
            color.setStroke()
            line.stroke()
            return true
        }
    }

    private static func same(_ a: NSColor, _ b: NSColor) -> Bool {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return a == b }
        return abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent) < 0.02
    }

    /// ⌥⌘L toggles the panel from anywhere. Carbon is still the only API for a
    /// global hotkey that needs no Accessibility permission.
    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            guard let ctx else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { me.toggle() } }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(cmdKey | optionKey),
                            EventHotKeyID(signature: OSType(0x4C4F_4B49), id: 1),  // "LOKI"
                            GetApplicationEventTarget(), 0, &hotKey)
    }
}
