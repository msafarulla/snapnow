import AppKit
import FlutterMacOS
import ScreenCaptureKit

/// A short notice near the bottom of the screen that fades on its own. It can carry a preview of
/// copied text (`detail`); it stays while the mouse is over it and never takes focus.
enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ message: String, symbol: String = "checkmark.circle.fill", detail: String? = nil, footnote: String? = nil,
                     lasting: Bool = false) {
        panel?.orderOut(nil)
        hideWork?.cancel()

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = Theme.accent
        let title = NSTextField(labelWithString: message)
        title.font = Theme.font(13, bold: detail != nil)
        title.textColor = Theme.text
        let header = NSStackView(views: [icon, title])
        header.spacing = 8

        let stack = NSStackView(views: [header])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 11, right: 16)
        if let detail {
            // The copied text itself: up to three lines, monospaced so codes and commands read clearly
            let lines = detail.split(separator: "\n", omittingEmptySubsequences: false)
            var preview = lines.prefix(3).joined(separator: "\n")
            if lines.count > 3 { preview += "\n…" }
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let body = NSTextField(wrappingLabelWithString: preview)
            body.font = font
            body.textColor = Theme.dimText
            body.maximumNumberOfLines = 4
            body.lineBreakMode = .byTruncatingTail
            // Size to the text (up to 560 pt) so the right edge keeps its padding
            let widest = preview.split(separator: "\n").map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            let width = min(ceil(widest) + 14, 560)
            body.preferredMaxLayoutWidth = width
            body.widthAnchor.constraint(equalToConstant: width).isActive = true
            stack.addArrangedSubview(body)
        }
        if let footnote {
            let note = NSTextField(labelWithString: footnote)
            note.font = Theme.font(11)
            note.textColor = Theme.muted
            stack.addArrangedSubview(note)
        }

        let background = HoverView()
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        background.layer?.borderColor = Theme.border.cgColor
        background.layer?.borderWidth = 1
        if Theme.isGlass {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(blur)
            NSLayoutConstraint.activate([
                blur.leadingAnchor.constraint(equalTo: background.leadingAnchor),
                blur.trailingAnchor.constraint(equalTo: background.trailingAnchor),
                blur.topAnchor.constraint(equalTo: background.topAnchor),
                blur.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            ])
        } else {
            background.layer?.backgroundColor = Theme.raised.withAlphaComponent(0.97).cgColor
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])

        let size = stack.fittingSize
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let p = NSPanel(contentRect: NSRect(x: screen.midX - size.width / 2, y: screen.minY + 80, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = detail == nil   // text previews can be hovered to keep them up
        p.appearance = Theme.appearance
        p.collectionBehavior = [.canJoinAllSpaces, .transient]
        p.contentView = background
        p.orderFrontRegardless()
        panel = p

        let duration: TimeInterval = detail == nil ? (lasting ? 6 : 1.8) : 4.5
        background.onHover = { inside in
            hideWork?.cancel()
            if !inside { scheduleHide(p, after: 1.5) }
        }
        scheduleHide(p, after: duration)
    }

    private static func scheduleHide(_ p: NSPanel, after seconds: TimeInterval) {
        let work = DispatchWorkItem {
            guard panel === p else { return }
            p.orderOut(nil)
            panel = nil
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// Reports the mouse entering and leaving, so a toast can stay up while you read it.
private final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// The delay timer's countdown, big in the middle of the picked area (or of the screen with the mouse): you can
/// see how long is left while you open a menu or hover something. Click-through, and kept out of captures.
enum CountdownHUD {
    private static var panel: NSPanel?
    private static var number: NSTextField?

    static func show(_ seconds: Int, centeredOn area: CGRect? = nil) {
        if panel == nil { build(area) }
        guard let panel, let number else { return }
        number.stringValue = "\(seconds)"
        panel.orderFrontRegardless()
        // A small pop on each tick
        guard let layer = panel.contentView?.layer else { return }
        let pop = CABasicAnimation(keyPath: "opacity")
        pop.fromValue = 0.55
        pop.toValue = 1
        pop.duration = 0.25
        layer.add(pop, forKey: "tick")
    }

    static func hide() {
        panel?.orderOut(nil)
        panel = nil
        number = nil
    }

    private static func build(_ area: CGRect?) {
        let side: CGFloat = 150
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 84, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        let caption = NSTextField(labelWithString: "Capturing in")
        caption.font = Theme.font(12)
        caption.textColor = NSColor.white.withAlphaComponent(0.75)
        caption.alignment = .center
        let stack = NSStackView(views: [caption, label])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        let background = NSView()
        background.wantsLayer = true
        background.layer?.cornerRadius = 28
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
        ])

        let mouse = NSEvent.mouseLocation
        let centre = area ?? (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]).frame
        let p = NSPanel(contentRect: NSRect(x: centre.midX - side / 2, y: centre.midY - side / 2, width: side, height: side),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu // above a menu opened during the countdown
        p.ignoresMouseEvents = true
        p.sharingType = .none // kept out of screenshots
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = background
        panel = p
        number = label
    }
}


/// Shift+click (Shift alone, no other modifier) anywhere on screen pops a pointing-hand emoji at the click: it scales in,
/// swings 45 degrees about its fingertip, holds about three seconds, then fades. Was Option+click until 1.88.23;
/// the browser automation no longer has its own copy (engineer 2026-12-14: SnapNow feature only). The global mouse monitor needs no extra permission; clicks inside
/// SnapNow's own windows are not shown. Menu toggle "Shift+Click Hand" (default on).
final class AltClickHand {
    static let shared = AltClickHand()
    private var monitor: Any?
    private var size = CGSize(width: 90, height: 90)         // points; set from the drawn emoji (90 wide, like the old hand)
    private var tip = CGPoint(x: 0, y: 45)                   // fingertip, from the picture's top-left; set from the emoji
    private let reach: CGFloat = 150                          // overlay window is (2 x reach) square: room for the swing

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard UserDefaults.standard.bool(forKey: Prefs.altClickHand),
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == [.shift] else { return }
            self?.show(at: NSEvent.mouseLocation)
        }
    }

    /// The Apple emoji \u{1F448} drawn at 3x, cropped to its visible pixels; the fingertip is the middle of the leftmost visible
    /// column (the emoji points left, so the 45 degree clockwise swing leaves it pointing up-left like a cursor).
    private lazy var image: CGImage? = {
        let px = 300
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let font = NSFont(name: "Apple Color Emoji", size: CGFloat(px) * 0.75) ?? NSFont.systemFont(ofSize: CGFloat(px) * 0.75)
        let glyph = NSAttributedString(string: "\u{1F448}", attributes: [.font: font])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let g = glyph.size()
        glyph.draw(at: NSPoint(x: (CGFloat(px) - g.width) / 2, y: (CGFloat(px) - g.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        guard let full = ctx.makeImage(), let data = ctx.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: px * px * 4)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * px + x) * 4 + 3] }    // row 0 = top of the picture
        var minX = px, maxX = -1, minY = px, maxY = -1
        for y in 0..<px { for x in 0..<px where alpha(x, y) > 24 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX > minX, maxY > minY else { return nil }
        let rows = (minY...maxY).filter { alpha(minX, $0) > 24 }
        let tipY = CGFloat(rows.reduce(0, +)) / CGFloat(max(rows.count, 1))
        let w = CGFloat(maxX - minX + 1), h = CGFloat(maxY - minY + 1)
        size = CGSize(width: 90, height: 90 * h / w)                               // as wide as the old hand
        tip = CGPoint(x: 0, y: (tipY - CGFloat(minY)) / h * size.height)
        return full.cropping(to: CGRect(x: minX, y: minY, width: Int(w), height: Int(h)))
    }()

    private func show(at point: NSPoint) {
        guard let cg = image else { return }
        let window = NSWindow(contentRect: NSRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: reach * 2, height: reach * 2))
        content.wantsLayer = true
        window.contentView = content

        let hand = CALayer()
        hand.bounds = CGRect(origin: .zero, size: size)
        // anchor on the fingertip (layer y runs upward, the tip was measured from the top)
        hand.anchorPoint = CGPoint(x: tip.x / size.width, y: 1 - tip.y / size.height)
        hand.position = CGPoint(x: reach, y: reach)
        hand.contents = cg
        hand.contentsGravity = .resizeAspect
        hand.contentsScale = window.backingScaleFactor
        hand.shadowOpacity = 0.35
        hand.shadowRadius = 2
        hand.shadowOffset = CGSize(width: 0, height: -2)
        hand.opacity = 0
        content.layer?.addSublayer(hand)
        window.orderFrontRegardless()

        // CSS rotate(45deg) turns clockwise on screen; Core Animation's positive angle is counter-clockwise
        let spring = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)
        let intro = CAAnimationGroup()
        let scaleIn = CABasicAnimation(keyPath: "transform.scale"); scaleIn.fromValue = 0.3; scaleIn.toValue = 1
        let turn = CABasicAnimation(keyPath: "transform.rotation.z"); turn.fromValue = 0; turn.toValue = -Double.pi / 4
        let fadeIn = CABasicAnimation(keyPath: "opacity"); fadeIn.fromValue = 0; fadeIn.toValue = 1
        intro.animations = [scaleIn, turn, fadeIn]
        intro.duration = 0.9
        intro.timingFunction = spring
        intro.fillMode = .forwards
        intro.isRemovedOnCompletion = false
        hand.add(intro, forKey: "intro")

        let outro = CAAnimationGroup()
        let fadeOut = CABasicAnimation(keyPath: "opacity"); fadeOut.fromValue = 1; fadeOut.toValue = 0
        let shrink = CABasicAnimation(keyPath: "transform.scale"); shrink.fromValue = 1; shrink.toValue = 0.85
        let hold = CABasicAnimation(keyPath: "transform.rotation.z"); hold.fromValue = -Double.pi / 4; hold.toValue = -Double.pi / 4
        outro.animations = [fadeOut, shrink, hold]
        outro.duration = 0.9
        outro.beginTime = CACurrentMediaTime() + 3.2
        outro.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        outro.fillMode = .both
        outro.isRemovedOnCompletion = false
        hand.add(outro, forKey: "outro")

        DispatchQueue.main.asyncAfter(deadline: .now() + 4.3) { window.orderOut(nil); window.close() }
    }
}


/// Draw mode for sessions: double-tap Option lays a clear glass over the screen under the mouse (a transparent,
/// borderless SnapNow editor window, top strip and right panel floating on it, every tool) so you can draw arrows,
/// boxes and highlights over the live desktop; double-tap Option again (or ⌘W) lifts it.
/// What you drew stays until you leave; the scratch canvas file is deleted on exit unless you saved over it.
/// A tap is Option pressed and released alone, quickly, with no key, click or scroll in between (so
/// Option shortcuts never count). Needs Accessibility for the global modifier monitor.
final class LiveDraw {
    static let shared = LiveDraw()
    /// A session is over and its drawing saved (Settings › Defaults then applies what came in meanwhile).
    static let ended = Notification.Name("SnapNowDrawModeEnded")
    private(set) var active = false
    private var monitors: [Any] = []
    private var downAt: Date?
    private var lastTap: Date?
    private var dirty = false
    private var saved: (frame: NSRect, level: NSWindow.Level, mask: NSWindow.StyleMask, shadow: Bool, opaque: Bool, color: NSColor, flutter: NSColor?,
                    spaces: NSWindow.CollectionBehavior)?
    /// The display draw mode opened on, fixed for the whole session (the re-checks after 0.3/0.8 s must not follow the mouse).
    private var drawScreen: NSScreen?
    /// The display the glass is on (test control status.json "drawScreen").
    var drawScreenName: String? { drawScreen?.localizedName }
    /// The app you were in when draw mode opened: it gets the focus back when the glass is lifted.
    private var previousApp: NSRunningApplication?
    private var session: (url: URL, modified: Date, size: Int)?
    /// The editor (or Library) was open when draw mode began: it comes back when the glass is lifted (bringBackEditor).
    private var reopenEditor = false
    private let promptedKey = "liveDraw.promptedAccessibility"

    func start() {
        guard monitors.isEmpty else { return }
        if !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: promptedKey) {
            UserDefaults.standard.set(true, forKey: promptedKey)
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        // macOS also wants Input Monitoring to see a modifier key (double-tap Option) outside this app
        if !CGPreflightListenEventAccess(), !UserDefaults.standard.bool(forKey: "liveDraw.promptedInputMonitoring") {
            UserDefaults.standard.set(true, forKey: "liveDraw.promptedInputMonitoring")
            _ = CGRequestListenEventAccess()
        }
        let busy: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in self?.flags(e) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in self?.flags(e); return e }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: busy, handler: { [weak self] _ in self?.dirty = true }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: busy, handler: { [weak self] e in self?.dirty = true; return e }) { monitors.append(m) }
    }

    private func flags(_ event: NSEvent) {
        guard UserDefaults.standard.bool(forKey: Prefs.liveDraw) else { return }
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        if f == [.option] {
            downAt = Date(); dirty = false
        } else if f.isEmpty, let down = downAt {
            downAt = nil
            let now = Date()
            if !dirty, now.timeIntervalSince(down) < 0.3 {
                if let last = lastTap, now.timeIntervalSince(last) < 0.45 { lastTap = nil; doubleTap() } else { lastTap = now }
            } else {
                lastTap = nil
            }
        } else {
            downAt = nil; lastTap = nil
        }
    }

    private var editorWindow: NSWindow? { NSApp.windows.first { $0 is MainFlutterWindow } }

    /// A double-tap of Option: always draw mode, on or off. The Matrix rain has its own shortcut and menu item.
    func doubleTap() { toggle() }

    func toggle() {
        if leaving { openWhenDone.toggle(); return }   // a double-tap while the last session is still being saved
        active ? leave() : enter()
    }

    /// Which macOS permission the double-tap is missing, if any (nil when it can hear the Option key).
    static var missingPermission: String? {
        if !CGPreflightListenEventAccess() { return "Input Monitoring" }
        if !AXIsProcessTrusted() { return "Accessibility" }
        return nil
    }
    static func openPermissionSettings() {
        let pane = CGPreflightListenEventAccess() ? "Privacy_Accessibility" : "Privacy_ListenEvent"
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }

    private func enter() {
        MatrixRain.shared.stop()          // draw mode and the Matrix rain never run together (the rain would cover the glass)
        guard let screen = LiveDraw.targetScreen(), let url = glassCanvas(for: screen) else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        session = (url, (attrs?[.modificationDate] as? Date) ?? Date(), (attrs?[.size] as? Int) ?? 0)
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        drawScreen = screen
        active = true
        // An open editor or Library (perhaps on another Space, or stepped aside for a full-screen app) is the window that
        // becomes the glass: it is taken off its Space first and comes back afterwards. For the session SnapNow is a menu bar
        // app: a Dock app's window cannot sit on another app's full-screen Space, so the activation below would make macOS
        // slide to a desktop Space and the glass would cover that one instead of the screen you were looking at.
        if let w = editorWindow {
            reopenEditor = reopenEditor || w.isVisible || DockPresence.shared.parked
            if w.isVisible { w.orderOut(nil) }
        }
        DockPresence.shared.parked = false
        if NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
        // Dart starts on the new empty glass at once, in parallel with the window work below. Its replies to the main thread
        // (isVisible, drawReady) are handled only after enter() returns, so they always find the window on screen on this Space.
        glassShown = false
        SnapLiteNative.shared?.invoke("openDraw", url.path)
        // The window is put on screen HERE, on the current Space, before SnapNow is activated: activating first lets macOS
        // switch to the Space the editor window last belonged to (where the previous session was opened).
        expand()                          // clear, display-sized, on every Space for the session
        editorWindow?.alphaValue = 0
        editorWindow?.orderFrontRegardless()
        takeFocus()
        // Invisible until Dart reports the new, empty glass painted (drawReady -> revealGlass): until Flutter paints a frame
        // the window still shows its last one (the previous session's drawing, or the open editor with its opaque backdrop).
        // Fallback if the report never comes; Dart may first save the open picture's edits, so it waits a while.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.revealGlass() }
        startSampling()                   // brightness sampling (adaptive icon colour) starts after the window work
        for delay in [0.3, 0.8] {         // once more after Flutter shows it, in case the window manager resized it
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in if self?.active == true { self?.expand() } }
        }
    }

    private var activeObserver: NSObjectProtocol?

    /// Makes the glass the key window of the active app, so the pointer gets the tool's cursor and hover reaches Flutter
    /// at once (not only after a first click). macOS 14's cooperative NSApp.activate() is refused while another app is
    /// frontmost (a double-tap is no click into SnapNow), so the old, forcing activation is used. That is safe for Spaces
    /// only because the window is already on screen on every Space (expand + orderFrontRegardless before this).
    private func takeFocus() {
        guard let w = editorWindow else { return }
        w.acceptsMouseMovedEvents = true
        if let o = activeObserver { NotificationCenter.default.removeObserver(o) }
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if let o = self.activeObserver { NotificationCenter.default.removeObserver(o); self.activeObserver = nil }
            self.makeGlassKey()
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKey()
        if NSApp.isActive { makeGlassKey() }
        // belt and braces: activation is asynchronous; once more shortly after in case the notification came before the observer
        for delay in [0.2, 0.5, 1.0] {     // after the window is key: Flutter re-sends the tool's cursor
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.active else { return }
                SnapLiteNative.shared?.invoke("cursorKick")
            }
        }
        for delay in [0.12, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.active, let w = self.editorWindow, !w.isKeyWindow || !NSApp.isActive else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.makeGlassKey()
            }
        }
    }

    /// Key + a cursor refresh: a zero-distance mouse-moved at the pointer, so Flutter sees hover and sets the tool cursor
    /// without waiting for the user to move or click (a move is not a click, so the first click still draws).
    private func makeGlassKey() {
        guard active, let w = editorWindow, w.isVisible else { return }
        w.makeKey()
        let p = NSEvent.mouseLocation
        let top = NSScreen.screens.first?.frame.maxY ?? 0                 // CG event coordinates: top-left of the first display
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: p.x, y: top - p.y), mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    /// Where the glass goes: the display of the window you are working in (the frontmost app's frontmost window),
    /// else the display under the mouse, else the main display. SnapNow's own windows never decide it.
    static func targetScreen() -> NSScreen? {
        let me = ProcessInfo.processInfo.processIdentifier
        let underPointer = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != me {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let mainHeight = NSScreen.screens.first?.frame.maxY ?? 0       // CG window bounds are top-left based on the first display
            var withWindows: [NSScreen] = []                               // front to back
            for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == front && (w[kCGWindowLayer as String] as? Int) == 0 {
                guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
                      r.width > 40, r.height > 40 else { continue }
                let centre = NSPoint(x: r.midX, y: mainHeight - r.midY)
                if let s = NSScreen.screens.first(where: { NSMouseInRect(centre, $0.frame, false) }), !withWindows.contains(s) { withWindows.append(s) }
            }
            // The app you are in can have a window on each display (a full-screen one on each, say): then the display you are
            // pointing at is the one you mean - the glass must not open on the other display and take the keyboard there.
            // With the pointer on a display where that app has no window, it is the display of its frontmost window, as before.
            if let underPointer, withWindows.contains(underPointer) { return underPointer }
            if let first = withWindows.first { return first }
        }
        return underPointer ?? NSScreen.main
    }

    /// A fully transparent PNG the size of the display in pixels: the "glass" the drawing goes on.
    private func glassCanvas(for screen: NSScreen) -> URL? {
        let scale = screen.backingScaleFactor
        let w = Int(screen.frame.width * scale), h = Int(screen.frame.height * scale)
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SnapLite", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The empty picture is built (and PNG-encoded, slow on a 5K display) once per display size; each session gets a cheap copy,
        // because the session file is later written to (markup) and so cannot be shared.
        let template = dir.appendingPathComponent("glass-template-\(w)x\(h).png")
        if !FileManager.default.fileExists(atPath: template.path) {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let cg = ctx.makeImage() else { return nil }
            let rep = NSBitmapImageRep(cgImage: cg)
            rep.size = screen.frame.size
            guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: template)) != nil else { return nil }
        }
        // old session files are not needed once they have been captured
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent.hasPrefix("glass-") && !f.lastPathComponent.hasPrefix("glass-template-") {
            try? FileManager.default.removeItem(at: f)
        }
        let url = dir.appendingPathComponent("glass-\(Int(Date().timeIntervalSince1970 * 1000)).png")
        return (try? FileManager.default.copyItem(at: template, to: url)) != nil ? url : nil
    }

    // The frosted layer under Flutter, visible only inside the floating cards (see EditorPageState._glassTheme). It lives in a
    // child window just below the editor window: subviews of Flutter's own view would be drawn over Flutter's content.
    private var frostWindow: NSWindow?
    private var frost: NSVisualEffectView?

    private var glassKey = ""

    func setGlass(rects: [CGRect], radius: CGFloat, dark: Bool, useFrost: Bool) {
        guard active, let w = editorWindow else { return }
        lastRects = rects
        let key = "\(rects)|\(radius)|\(dark)|\(useFrost)|\(w.frame)"
        if key == glassKey { return }                 // nothing changed: skip rebuilding the display-sized mask
        glassKey = key
        guard useFrost else { removeFrost(); return }
        if frostWindow == nil {
            let fw = NSWindow(contentRect: w.frame, styleMask: .borderless, backing: .buffered, defer: false)
            fw.isOpaque = false
            fw.backgroundColor = .clear
            fw.hasShadow = false
            fw.ignoresMouseEvents = true
            fw.isReleasedWhenClosed = false
            fw.level = w.level
            fw.collectionBehavior = w.collectionBehavior      // same Space (and full-screen Space) as the glass
            let v = NSVisualEffectView(frame: NSRect(origin: .zero, size: w.frame.size))
            v.autoresizingMask = [.width, .height]
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            fw.contentView = v
            w.addChildWindow(fw, ordered: .below)
            frostWindow = fw
            frost = v
        }
        guard let fw = frostWindow, let v = frost else { return }
        fw.setFrame(w.frame, display: true)
        v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        v.material = dark ? .hudWindow : .popover      // .hudWindow is dark in both appearances; .popover is the light, bright frost
        v.maskImage = NSImage(size: w.frame.size, flipped: true) { _ in      // flipped: window points, y down, as Flutter reports them
            NSColor.black.setFill()
            for r in rects { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() }
            return true
        }
    }

    private func expand() {
        guard let w = editorWindow, let screen = drawScreen ?? LiveDraw.targetScreen() else { return }
        let flutter = w.contentViewController as? FlutterViewController
        if saved == nil {
            saved = (w.frame, w.level, w.styleMask, w.hasShadow, w.isOpaque, w.backgroundColor, flutter?.backgroundColor, w.collectionBehavior)
        }
        // on every Space while the glass is up (also over a full-screen app): a window that is on the current Space can never
        // make macOS switch Spaces when SnapNow (or window_manager on the Dart side) activates or orders it front
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // borderless: no title bar, traffic lights, rounded corners or shadow; the picture is the screen itself
        (w as? MainFlutterWindow)?.drawMode = true
        w.styleMask = [.borderless]
        w.hasShadow = false
        w.isOpaque = false
        w.backgroundColor = .clear
        flutter?.backgroundColor = .clear
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)   // over the menu bar and Dock
        w.setFrame(screen.frame, display: true, animate: false)
    }

    /// Back to the editor's normal size and place; also called before any normal editor open so it never opens full-screen.
    func restoreWindow() {
        guard let saved, let w = editorWindow else { return }
        (w as? MainFlutterWindow)?.drawMode = false
        w.styleMask = saved.mask
        w.isOpaque = saved.opaque
        w.backgroundColor = saved.color
        if let f = w.contentViewController as? FlutterViewController, let c = saved.flutter { f.backgroundColor = c }
        w.hasShadow = saved.shadow
        w.level = saved.level
        w.setFrame(saved.frame, display: true, animate: false)
        w.collectionBehavior = saved.spaces
        self.saved = nil
    }

    /// The editor or Library that was open when draw mode began, back as it was (Dart reopens its picture): just behind the
    /// app you are in, or, when that app fills the screen (full screen), waiting in the Dock and ⌘-Tab as when the editor
    /// steps aside for a full-screen app, shown when SnapNow is switched to.
    private func bringBackEditor() {
        guard reopenEditor, let w = editorWindow, !w.isVisible else { reopenEditor = false; return }
        reopenEditor = false
        let me = ProcessInfo.processInfo.processIdentifier
        let centre = CGPoint(x: w.frame.midX, y: w.frame.midY)
        let screen = (NSScreen.screens.first { $0.frame.contains(centre) } ?? NSScreen.main)?.frame ?? .zero
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let front = list.first { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t) != me }
        let bounds = (front?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
        if let b = bounds, b.width >= screen.width, b.height >= screen.height * 0.85 {
            DockPresence.shared.parked = true
            DockPresence.shared.update()
        } else if let number = front?[kCGWindowNumber as String] as? Int {
            w.order(.below, relativeTo: number)
        } else {
            w.orderBack(nil)
        }
    }

    /// ⌘W / Esc / the editor's close while in draw mode.
    func endFromEditor() { if active { leave() } }

    private var glassShown = true

    /// Dart has painted the new session's empty glass (or the fallback fired): fade the window in. Once per session.
    func revealGlass() {
        guard active, !leaving, !glassShown, let w = editorWindow else { return }
        glassShown = true
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.08; w.animator().alphaValue = 1 }   // a short fade, not a pop
    }

    // ---- Adaptive icon colour: how bright is the live screen behind each strip? ----
    private var lastRects: [CGRect] = []
    private var sampling: Task<Void, Never>?

    private func startSampling() {
        sampling?.cancel()
        sampling = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.active {
                await self.sampleOnce()
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    /// The screen without SnapNow's own windows (so the overlay does not measure itself), averaged under each reported strip.
    private func log(_ m: String) {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SnapLite/trace.log")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write("\(Date()) live-draw \(m)\n".data(using: .utf8)!); try? h.close() }
    }

    private var cachedContent: (at: Date, content: SCShareableContent)?

    @MainActor private func sampleOnce() async {
        guard active, !lastRects.isEmpty, let w = editorWindow, let screen = w.screen ?? NSScreen.main,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            log("sample skipped: active=\(active) rects=\(lastRects.count)"); return
        }
        // The window list is the costly part: reuse it for a few seconds (SnapNow's own windows do not change while drawing)
        if cachedContent == nil || Date().timeIntervalSince(cachedContent!.at) > 4 {
            do { cachedContent = (Date(), try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)) }
            catch { log("sample: SCShareableContent failed \(error)"); return }
        }
        guard let content = cachedContent?.content, let display = content.displays.first(where: { $0.displayID == id }) else { log("sample: no display \(id)"); return }
        let mine = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingWindows: mine)
        // Only the strips, as tiny images: on a 5K display a whole-screen capture every tick was the expensive part
        var lumas: [Double] = []
        for r in lastRects {
            let config = SCStreamConfiguration()
            config.sourceRect = r                                   // display points, origin top-left
            config.width = max(2, Int(r.width / 6))
            config.height = max(2, Int(r.height / 6))
            config.showsCursor = false
            guard let part = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { lumas.append(0.5); continue }
            lumas.append(LiveDraw.luminance(of: part))
        }
        SnapLiteNative.shared?.invoke("glassLuma", lumas)
    }

    /// Mean relative brightness of an image, 0 (black) ... 1 (white).
    private static func luminance(of image: CGImage) -> Double {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0.5 }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var sum = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            sum += 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])
        }
        return sum / Double(n * n) / 255
    }

    private func removeFrost() {
        glassKey = ""
        if let fw = frostWindow { editorWindow?.removeChildWindow(fw); fw.orderOut(nil) }
        frostWindow = nil; frost = nil
    }

    private var leaving = false
    /// The glass is up, or still being lifted and saved: Settings › Defaults applies nothing meanwhile.
    var busy: Bool { active || leaving }
    /// The glass is being lifted and its marks saved right now (a second or two).
    var closing: Bool { leaving }
    /// The last "One by one" close (test control status.json "lastDrawClose"): speed, flight or fade, whether the editor
    /// answered before the wait ran out, and how long it took.
    private(set) var lastClose: [String: Any]?

    /// Asks the editor a yes/no [method]: "drawHasMarks" (anything drawn on the glass? picks the fly animation) or
    /// "drawFadeOut" (the marks go one by one; [argument] {"to": the menu bar icon as [x, y] from the window's top left, or
    /// null to only fade, "speed": DrawCloseSpeed raw value}; answers when the last is gone, false at once with nothing drawn).
    /// False after [within] seconds without an answer, so the glass always lifts.
    @MainActor private func askEditor(_ method: String, _ argument: Any? = nil, within: TimeInterval) async -> Bool {
        guard let invoker = SnapLiteNative.shared else { return false }
        final class Once { var done = false }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let finish = { (v: Bool) in if !once.done { once.done = true; c.resume(returning: v) } }
            invoker.invoke(method, argument) { finish(($0 as? Bool) ?? false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + within) { finish(false) }
        }
    }

    /// The screen as it is behind the glass (SnapNow's own windows left out), grabbed at once. Only the ScreenCaptureKit calls
    /// run here (async, not blocking the main thread); turning it into a file is writeShot(), off the main thread.
    @MainActor private func grabScreen(_ screen: NSScreen?) async -> CGImage? {
        guard let screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let mine = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let config = SCStreamConfiguration()
        config.width = Int(screen.frame.width * screen.backingScaleFactor)     // the glass canvas is exactly this size in pixels
        config.height = Int(screen.frame.height * screen.backingScaleFactor)
        config.showsCursor = false
        config.captureResolution = .best
        return try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingWindows: mine), configuration: config)
    }

    /// PNG encoding and writing of the grabbed screen as a normal capture file, on a background thread (slow on 5K).
    private static func writeShot(_ image: CGImage, pointSize: NSSize) async -> URL? {
        let url = Capture.newCaptureURL(prefix: "SnapNow Session")
        return await Task.detached(priority: .utility) { () -> URL? in
            let rep = NSBitmapImageRep(cgImage: image)
            rep.size = pointSize
            guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
            return (try? png.write(to: url)) != nil ? url : nil
        }.value
    }

    /// A double-tap that came while the previous session was still being saved: draw mode opens once that is done.
    private var openWhenDone = false

    /// The colour panel's own level and Spaces behaviour while presentOverGlass has it above the glass (nil: it has not).
    private var panelSaved: (panel: NSPanel, level: NSWindow.Level, spaces: NSWindow.CollectionBehavior)?

    /// Shows [panel] (the system colour panel, opened by the colour bar's "Any color" bubble) where it can be used while
    /// the glass is up. On its own it floats at .floating, far below the glass (main menu + 1): it showed through the clear
    /// glass, but every click on it landed on the glass (a new stroke, or the selection let go). So: just above the glass,
    /// on every Space (the glass may be over a full-screen app), on the glass's display, and key, so its first click counts.
    /// The selection on the glass stays; each change reaches Dart as "colorPicked" and recolours it. Lifting the glass
    /// closes the panel and gives it its own level back (dropPanel). False when the glass is not up: show it as usual.
    @discardableResult
    func presentOverGlass(_ panel: NSPanel) -> Bool {
        guard active, let w = editorWindow else { return false }
        if panelSaved == nil { panelSaved = (panel, panel.level, panel.collectionBehavior) }
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.level = NSWindow.Level(rawValue: w.level.rawValue + 1)
        if let screen = w.screen, !screen.visibleFrame.intersects(panel.frame) {   // e.g. last used on another display
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.maxX - panel.frame.width - 40, y: v.maxY - panel.frame.height - 40))
        }
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    /// The glass is going: a colour panel raised over it closes and gets its own level and Spaces behaviour back.
    private func dropPanel() {
        guard let saved = panelSaved else { return }
        panelSaved = nil
        saved.panel.orderOut(nil)
        saved.panel.level = saved.level
        saved.panel.collectionBehavior = saved.spaces
    }

    /// For the test control's status: the colour panel, if it has been opened, and where it is against the glass.
    var colorPanelStatus: [String: Any] {
        guard NSColorPanel.sharedColorPanelExists else { return ["exists": false] }
        let p = NSColorPanel.shared
        return ["exists": true, "visible": p.isVisible, "key": p.isKeyWindow, "level": p.level.rawValue,
                "glassLevel": editorWindow.map { $0.level.rawValue } ?? NSNull(), "raisedOverGlass": panelSaved != nil]
    }

    /// Lifting the glass. At once: the glass stops taking the mouse, the keyboard goes back to the app you were in, and the
    /// glass vanishes (Settings › Draw mode › Closing: "One by one" first sends each mark into the menu bar icon in turn, on the click-through glass;
    /// "Fly" lets it live on only as the click-through animation picture).
    /// Then, in the background: the screen behind it (grabbed first, before anything changes) becomes the picture under the
    /// drawing and the whole is saved as a normal capture (every mark still editable); an empty glass leaves nothing behind.
    private func leave() {
        guard !leaving, let w = editorWindow else { return }
        leaving = true
        active = false
        if let o = activeObserver { NotificationCenter.default.removeObserver(o); activeObserver = nil }
        sampling?.cancel(); lastRects = []
        dropPanel()
        let screen = w.screen ?? drawScreen ?? NSScreen.main
        let close = DrawClose.current
        let animate = close == .fly
        // 1. Input and focus back, now. The window stays ordered in (alpha 0 later) until Dart has saved: a hidden Flutter
        // window paints nothing, and the save may need it; click-through and inactive, it is in nobody's way.
        w.ignoresMouseEvents = true
        if close == .off { removeFrost(); w.alphaValue = 0 }
        if let prev = previousApp, !prev.isTerminated {
            prev.activate(options: [])            // it is on this Space, so nothing switches
        } else {
            NSApp.deactivate()
        }
        previousApp = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            // 2. The screen behind the glass, grabbed first (SnapNow's windows are left out, so the glass is not in it).
            async let grabbed = self.grabScreen(screen)
            // 3. The glass: with markup and the animation on, a picture of it flies to the menu bar icon in its own
            // click-through window; otherwise it just vanishes. Nothing here waits for the save.
            if close == .fade {
                // The tools go at once and the marks leave one by one, newest first, on the glass itself: each shrinks along
                // an arc into the menu bar icon, as the whole drawing does with "All at once" (Reduce Motion: each only
                // fades, quickly). Paced by Settings › Draw mode › Speed: at most 1.3 s (Fast) to 4.2 s (Slow), however much is
                // drawn; the glass goes when the last has, at once with nothing drawn. Only on screen: the save below still
                // has every mark.
                self.removeFrost()
                var icon: [Double]?
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let p = DrawCloseAnimation.iconPoint(in: w.frame) ?? CGPoint(x: w.frame.width - 80, y: w.frame.height - 12)
                    icon = [Double(p.x), Double(w.frame.height - p.y)]
                }
                let speed = DrawCloseSpeed.current
                let started = Date()
                let flown = await self.askEditor("drawFadeOut", ["to": icon.map { $0 as Any } ?? NSNull(), "speed": speed.rawValue] as [String: Any],
                                                 within: speed.wait)
                self.lastClose = ["speed": speed.rawValue, "fly": icon != nil, "answered": flown,
                                  "seconds": Date().timeIntervalSince(started), "wait": speed.wait]
                w.alphaValue = 0
                if flown, icon != nil { DrawCloseAnimation.pulseIcon() }
            } else if animate {
                async let picture = DrawCloseAnimation.snapshot(of: w)
                let drawn = await self.askEditor("drawHasMarks", within: 0.25)
                if !drawn { self.removeFrost(); w.alphaValue = 0 }
                let image = await picture
                if drawn, let image {
                    DrawCloseAnimation.play(image, frame: w.frame, level: w.level,
                                            fly: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                }
                self.removeFrost()
                w.alphaValue = 0
            }
            // 4. Background: the file, then Dart puts the screen under the drawing and saves it (or drops an empty glass).
            var shot: URL?
            if let image = await grabbed, let screen { shot = await LiveDraw.writeShot(image, pointSize: screen.frame.size) }
            let finish = { (kept: Bool) in
                if let shot, !kept { try? FileManager.default.removeItem(at: shot) }
                SnapLiteNative.shared?.invoke("capturesChanged")
                self.removeFrost()
                w.orderOut(nil)                   // out first: restoring the normal Spaces behaviour on a visible window could move it
                // Back to the editor's normal size and style a little later, while SnapNow sits in the background: resizing the
                // display-sized Flutter view takes the main thread ~40 ms. Skipped if a new session began; every editor or
                // Library open restores first anyway (Shell.openEditor / showLibrary).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    if let self, !self.active, !self.leaving { self.restoreWindow(); self.bringBackEditor() }
                }
                w.ignoresMouseEvents = false
                w.alphaValue = 1
                self.drawScreen = nil
                if let s = self.session {
                    let attrs = try? FileManager.default.attributesOfItem(atPath: s.url.path)
                    let unchanged = (attrs?[.modificationDate] as? Date) == s.modified && (attrs?[.size] as? Int) == s.size
                    if unchanged { try? FileManager.default.removeItem(at: s.url) }   // only ever a scratch canvas
                }
                self.session = nil
                self.leaving = false
                NotificationCenter.default.post(name: LiveDraw.ended, object: nil)
                if self.openWhenDone { self.openWhenDone = false; self.enter() }
            }
            if let invoker = SnapLiteNative.shared {
                invoker.invoke("closeDraw", shot?.path) { result in finish((result as? Bool) ?? false) }
            } else {
                finish(false)
            }
        }
    }
}

/// Draw mode's closing animation. Plays a still picture of the glass in a separate borderless, click-through window:
/// with markup it shrinks and flies in a slight arc into the menu bar icon (0.35 s, ease-in) and the icon gives one small
/// bounce; with nothing drawn (or Reduce Motion) it only fades (0.15 s). One image on one layer, no per-frame drawing.
enum DrawCloseAnimation {
    private static var window: NSWindow?

    /// The editor window alone as it looks now (transparent where nothing is drawn), at point size to stay cheap on 5K.
    @MainActor static func snapshot(of window: NSWindow) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let mine = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return nil }
        let config = SCStreamConfiguration()
        config.width = max(1, Int(window.frame.width))
        config.height = max(1, Int(window.frame.height))
        config.showsCursor = false
        config.backgroundColor = .clear
        config.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: mine), configuration: config)
    }

    static func play(_ image: CGImage, frame: NSRect, level: NSWindow.Level, fly: Bool) {
        window?.orderOut(nil)
        let w = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true          // clicks and typing go to the apps underneath while it plays
        w.sharingType = Recorder.shared.isRecording ? .readOnly : .none   // out of screenshots, but part of a screen recording
        w.level = level
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        let layer = CALayer()
        layer.frame = view.bounds
        layer.contents = image
        layer.contentsGravity = .resize
        view.layer?.addSublayer(layer)
        w.contentView = view
        w.setFrame(frame, display: false)
        w.orderFrontRegardless()
        window = w

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            if window === w { window = nil }
            w.orderOut(nil)
            if fly { pulseIcon() }
        }
        if fly {
            let start = CGPoint(x: frame.width / 2, y: frame.height / 2)
            let target = iconPoint(in: frame) ?? CGPoint(x: frame.width - 80, y: frame.height - 12)
            let path = CGMutablePath()
            path.move(to: start)
            path.addQuadCurve(to: target, control: CGPoint(x: start.x + (target.x - start.x) * 0.2, y: start.y + (target.y - start.y) * 0.95))
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1.0
            shrink.toValue = 0.03
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1.0, 0.9, 0.0]
            fade.keyTimes = [0, 0.65, 1]
            let group = CAAnimationGroup()
            group.animations = [move, shrink, fade]
            group.duration = 0.35
            group.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.position = target
            layer.transform = CATransform3DMakeScale(0.03, 0.03, 1)
            layer.opacity = 0
            layer.add(group, forKey: "fly")
        } else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1.0
            fade.toValue = 0.0
            fade.duration = 0.15
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.opacity = 0
            layer.add(fade, forKey: "fade")
        }
        CATransaction.commit()
    }

    /// Centre of the SnapNow menu bar icon in the animation window's coordinates, or nil when it is on another display.
    static func iconPoint(in frame: NSRect) -> CGPoint? {
        guard let b = Shell.shared.statusButton, let bw = b.window else { return nil }
        let r = bw.convertToScreen(b.convert(b.bounds, to: nil))
        let c = CGPoint(x: r.midX, y: r.midY)
        guard frame.insetBy(dx: -1, dy: -1).contains(c) else { return nil }
        return CGPoint(x: c.x - frame.minX, y: c.y - frame.minY)
    }

    /// One small bounce of the menu bar icon: "caught and stored".
    static func pulseIcon() {
        guard let b = Shell.shared.statusButton else { return }
        b.wantsLayer = true
        guard let l = b.layer else { return }
        let c = CGPoint(x: b.bounds.midX, y: b.bounds.midY)
        func around(_ s: CGFloat) -> NSValue {
            var m = CATransform3DMakeTranslation(c.x, c.y, 0)
            m = CATransform3DScale(m, s, s, 1)
            m = CATransform3DTranslate(m, -c.x, -c.y, 0)
            return NSValue(caTransform3D: m)
        }
        let bounce = CAKeyframeAnimation(keyPath: "transform")
        bounce.values = [around(1), around(1.3), around(0.92), around(1)]
        bounce.keyTimes = [0, 0.35, 0.7, 1]
        bounce.duration = 0.28
        l.add(bounce, forKey: "snapnowPulse")
    }
}
