import AppKit
import SwiftUI

// Deterministic native geometry/policy regression. Only hardware pointer input is
// injected by the build script; this does not claim physical WindowServer click delivery.
enum HitPointer { static var location = NSPoint.zero }
// The real AppDelegate and WidgetView run against disposable timers/preferences.
final class HitUnderlay: NSView {
    var clicks: [NSPoint] = []
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicks.append(convert(event.locationInWindow,from:nil)); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        let text = "底层窗口：透明处应穿透，控件上应拦截\nUnderlay clicks: \(clicks.count)\n1 / 2 = scale    P = prime    E = edit    R = rings    I = idle    Q = quit"
        (text as NSString).draw(at:NSPoint(x:24,y:bounds.height-90),withAttributes:[.font:NSFont.systemFont(ofSize:16),.foregroundColor:NSColor.labelColor])
        NSColor.systemOrange.setStroke()
        let line = NSBezierPath(); line.move(to:NSPoint(x:0,y:bounds.midY)); line.line(to:NSPoint(x:bounds.width,y:bounds.midY)); line.stroke()
    }
}
final class HitFixture: NSObject, NSApplicationDelegate {
    let delegate = AppDelegate()
    var underlay: NSWindow!
    let surface = HitUnderlay()
    var timer: Timer?
    var keyMonitor: Any?
    let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LINGMINDER_WIDGET_QA_ROOT"] ?? "/private/tmp/LingMinder-hit-qa")
    let suite = "local.ling99.LingMinder.hit-qa.preferences"
    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults(suiteName:suite)!
        defaults.removePersistentDomain(forName:suite)
        var config = Configuration(); config.onboardingDone = true; config.audioHaptic = false
        config.hideFullscreen = true
        defaults.set(try! JSONEncoder().encode(config),forKey:"configuration.v1")
        delegate.applicationDidFinishLaunching(notification)
        underlay = NSWindow(contentRect:NSRect(x:300,y:260,width:720,height:420),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        underlay.title = "LingMinder mouse routing QA"; underlay.contentView = surface
        underlay.isReleasedWhenClosed = false; underlay.makeKeyAndOrderFront(nil)
        placeWidget()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, let key = event.charactersIgnoringModifiers?.lowercased() else { return event }
            switch key {
            case "1", "2": self.delegate.model.preferences.config.scale = key == "1" ? 1 : 1.4; self.placeWidget()
            case "p": self.delegate.model.preparePullTest?()
            case "e": self.delegate.model.draftOpen = true
            case "i": self.delegate.model.draftOpen = false; self.interaction?.holdPrimeForUITest = false; self.interaction?.phase = .idle
            case "r": for _ in 0..<4 { _ = try? self.delegate.model.core.create(kind:.task,title:"Hit QA",minutes:999) }; self.delegate.model.refresh()
            case "q": NSApp.terminate(nil)
            default: return event
            }
            return nil
        }
        timer = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { [weak self] _ in self?.record() }
        Task { @MainActor in await self.runChecks() }
    }
    func placeWidget() {
        let limits = delegate.screen!.visibleFrame, size = delegate.panel.logicalSize
        var config = delegate.model.preferences.config
        config.position = "custom"
        config.customPlacementVersion = nil
        config.customX = Double((500-limits.minX)/max(1,limits.width-size.width))
        config.customY = Double((410-limits.minY)/max(1,limits.height-size.height))
        delegate.model.preferences.config = config
    }
    var interaction: WidgetInteraction? {
        func find(_ view: NSView) -> WidgetInteraction? {
            if let view = view as? WidgetSurfaceView { return view.interaction }
            return view.subviews.lazy.compactMap(find).first
        }
        return delegate.panel.contentView.flatMap(find)
    }
    func record() {
        guard let interaction else { return }
        func rect(_ rect: NSRect?) -> [CGFloat] { guard let rect else { return [] }; return [rect.minX,rect.minY,rect.width,rect.height] }
        let json: [String:Any] = ["underlayClicks":surface.clicks.map { [$0.x,$0.y] },"phase":String(describing:interaction.phase),"entryVisible":interaction.entryVisible,"entry":rect(interaction.entry.screenRect),"logical":rect(delegate.panel.logicalFrame),"frame":rect(delegate.panel.frame),"ignoresMouseEvents":delegate.panel.ignoresMouseEvents,"captured":delegate.panel.hasMouseCapture,"mouse":[NSEvent.mouseLocation.x,NSEvent.mouseLocation.y],"draft":delegate.model.draftOpen,"scale":delegate.model.preferences.config.scale,"active":delegate.model.active.count]
        try? JSONSerialization.data(withJSONObject:json,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("state.json"),options:.atomic)
    }
    @MainActor func runChecks() async {
        func settle(_ seconds: Double = 0.18) async { try? await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000)) }
        var results: [[String:Any]] = []
        func check(_ name: String, _ actual: Bool, _ expected: Bool) {
            results.append(["name":name,"actual":actual,"expected":expected,"passed":actual == expected])
        }
        func probe(_ name: String, _ point: NSPoint, _ ignores: Bool) async {
            HitPointer.location = point; await settle()
            check(name,delegate.panel.ignoresMouseEvents,ignores)
        }
        await settle(0.5)
        check("upgrade resets the old fullscreen default", !delegate.model.preferences.config.hideFullscreen, true)
        delegate.model.preferences.config.hideFullscreen = true
        check("explicit fullscreen preference persists", Preferences(defaults: UserDefaults(suiteName: suite)).config.hideFullscreen, true)
        delegate.model.preferences.config.hideFullscreen = false
        check("public cross-application and Space behavior is set",
              delegate.panel.collectionBehavior.contains([.canJoinAllApplications, .canJoinAllSpaces, .fullScreenAuxiliary]), true)
        for scale: CGFloat in [1,1.4] {
            delegate.model.draftOpen = false
            delegate.model.preferences.config.scale = Double(scale)
            delegate.model.settingsOpen = true
            HitPointer.location = .zero
            interaction?.holdPrimeForUITest = false; interaction?.phase = .idle
            placeWidget(); await settle()
            guard let interaction, var entry = interaction.entry.screenRect else { fatalError("missing real rendered entry geometry") }
            let tag = " @ \(scale)x"
            let screen = delegate.screen!
            delegate.model.preferences.config.position = "top"
            await settle()
            entry = interaction.entry.screenRect!
            let packedTop = screen.widgetUsableFrame.maxY - (delegate.model.active.isEmpty ? 0 : 5 * scale)
            check("top preset touches usable top" + tag, abs(entry.maxY - packedTop) < 1, true)
            placeWidget(); await settle()
            entry = interaction.entry.screenRect!
            if let view = interaction.entry.view as? WidgetSurfaceView {
                let start = NSPoint(x: entry.midX, y: entry.midY)
                func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: delegate.panel.convertPoint(fromScreen: point),
                       modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                       windowNumber: delegate.panel.windowNumber, context: nil, eventNumber: 1,
                       clickCount: 1, pressure: 1)!
                }
                HitPointer.location = start
                view.mouseDown(with: event(.leftMouseDown, at: start))
                let top = NSPoint(x: start.x, y: screen.frame.maxY - 1)
                HitPointer.location = top
                view.mouseDragged(with: event(.leftMouseDragged, at: top))
                let draggedTop = delegate.panel.logicalFrame.maxY
                view.mouseUp(with: event(.leftMouseUp, at: top))
                await settle()
                check("drop at the top survives normal AppKit reposition" + tag,
                      abs(draggedTop - delegate.panel.logicalFrame.maxY) < 1 &&
                      delegate.model.preferences.config.customPlacementVersion == 2 &&
                      abs(delegate.model.preferences.config.customY - 1) < 0.01, true)
            } else { check("native drag surface exists" + tag, false, true) }
            placeWidget(); await settle()
            entry = interaction.entry.screenRect!
            await probe("body accepts"+tag,NSPoint(x:entry.midX,y:entry.midY),false)
            await probe("transparent space above passes"+tag,NSPoint(x:entry.midX,y:entry.maxY+24*scale),true)
            await probe("transparent space below passes"+tag,NSPoint(x:entry.midX,y:entry.minY-24*scale),true)
            await probe("rounded corner passes"+tag,NSPoint(x:entry.minX+scale,y:entry.minY+scale),true)
            interaction.holdPrimeForUITest = true; interaction.phase = .primed; await settle()
            entry = interaction.entry.screenRect!
            await probe("gap between controls passes"+tag,NSPoint(x:entry.maxX+4*scale,y:entry.midY),true)
            await probe("time bar body accepts"+tag,NSPoint(x:entry.maxX+72*scale,y:entry.midY),false)
            await probe("time bar upper padding passes"+tag,NSPoint(x:entry.maxX+72*scale,y:entry.maxY+24*scale),true)
            delegate.model.draftOpen = true; await settle()
            entry = interaction.entry.screenRect!
            await probe("editor text field accepts"+tag,NSPoint(x:entry.maxX+95*scale,y:entry.midY),false)
            await probe("editor upper padding passes"+tag,NSPoint(x:entry.maxX+95*scale,y:entry.maxY+24*scale),true)
            delegate.model.draftOpen = false; interaction.holdPrimeForUITest = true; interaction.phase = .primed
            if delegate.model.active.isEmpty {
                let process = Process()
                process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lingminder-cli")
                process.arguments = ["create", "--kind", "task", "--title", "CLI in native widget", "--in", "999"]
                let status = await withCheckedContinuation { continuation in
                    process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                    do { try process.run() }
                    catch { continuation.resume(returning: Int32(-1)) }
                }
                await settle()
                check("CLI-created task has a rendered ring" + tag,
                      status == 0 && delegate.model.active.contains { item in
                        item.title == "CLI in native widget" && interaction.rings[item.id]?.screenRect != nil
                      }, true)
            }
            await settle()
            if let ring = interaction.rings.values.first?.screenRect {
                await probe("ring body accepts"+tag,NSPoint(x:ring.midX,y:ring.midY),false)
                await probe("ring cancel badge accepts"+tag,NSPoint(x:ring.maxX-7.5*scale,y:ring.maxY-7.5*scale),false)
                await probe("ring upper padding passes"+tag,NSPoint(x:ring.midX,y:ring.maxY+15*scale),true)
            } else { check("rendered ring exists"+tag,false,true) }
            delegate.panel.hasMouseCapture = true
            await probe("drag keeps capture outside controls"+tag,NSPoint(x:10,y:10),false)
            delegate.panel.hasMouseCapture = false
            await probe("release restores pass through"+tag,NSPoint(x:10,y:10),true)
            interaction.holdPrimeForUITest = false; interaction.phase = .idle
            entry = interaction.entry.screenRect!
            HitPointer.location = NSPoint(x:entry.midX,y:entry.maxY+24*scale); await settle(0.95)
            check("24 points away does not expand"+tag,interaction.phase == .idle,true)
        }
        delegate.model.settingsOpen = false
        HitPointer.location = .zero
        await settle(1)
        check("idle plus stays visible in always-on mode", interaction?.entryVisible == true, true)
        check("normal application activation policy", NSApp.activationPolicy() == .regular, true)
        delegate.model.preferences.config.alwaysVisible = false
        await settle(1.8)
        check("widget can be hidden when always-on is off", delegate.panel.isVisible, false)
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        await settle()
        check("application reopen reveals the idle plus", delegate.panel.isVisible && interaction?.entryVisible == true, true)
        delegate.model.widgetRevealUntil = .distantPast
        delegate.model.preferences.config.alwaysVisible = true
        do {
            let historyItem = try delegate.model.createItem(kind: .task, title: "Archived QA", text: "99")
            _ = try delegate.model.finishItem(historyItem.id, cancelled: false)
            check("closed history does not retain finished items", delegate.model.history.items.isEmpty, true)
            delegate.openHistory()
            let history = delegate.model.history
            check("history window reads finished items", history.items.contains { $0.id == historyItem.id }, true)
            history.query = "Archived QA"
            let window = delegate.windows["history"]!
            window.close()
            check("closing history drops its controller and items",
                  window.contentViewController == nil && history.items.isEmpty, true)
            delegate.openHistory()
            check("reopening history restores search and reads saved rows",
                  history.query == "Archived QA" && history.items.contains { $0.id == historyItem.id }, true)
            window.close()
            delegate.model.delete(historyItem.id)
        } catch {
            check("history fixture actions succeeded", false, true)
        }
        if let hostPath = ProcessInfo.processInfo.environment["LINGMINDER_SPACE_HOST"] {
            let marker = root.appendingPathComponent("fullscreen-ready")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = [marker.path]
            let foreign = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: hostPath), configuration: configuration)
            defer { foreign?.terminate() }
            for _ in 0..<60 where !FileManager.default.fileExists(atPath: marker.path) {
                await settle(0.2)
            }
            let didEnter = FileManager.default.fileExists(atPath: marker.path)
            check("independent app entered a native fullscreen Space", didEnter, true)
            if didEnter {
                await settle(1)
                func onScreen() -> Bool {
                    let numbers = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
                    return numbers?.contains { $0[kCGWindowNumber as String] as? Int == delegate.panel.windowNumber } == true
                }
                check("widget is mapped on top in the foreign fullscreen Space",
                      delegate.panel.isOnActiveSpace && onScreen(), true)
                check("passive overlay leaves the fullscreen app frontmost",
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == foreign?.processIdentifier, true)
                delegate.model.draftOpen = true
                await settle()
                check("editing gains a key window without leaving fullscreen",
                      delegate.panel.isKeyWindow && delegate.panel.isOnActiveSpace && onScreen(), true)
                delegate.model.draftOpen = false
                delegate.model.preferences.config.hideFullscreen = true
                await settle(1)
                check("fullscreen opt-out hides the widget", onScreen(), false)
                try? Data().write(to: URL(fileURLWithPath: marker.path + ".leave"), options: .atomic)
                let normal = marker.path + ".normal"
                for _ in 0..<60 where !FileManager.default.fileExists(atPath: normal) {
                    await settle(0.2)
                }
                await settle(1)
                print("Fullscreen exit diagnostic: marker=\(FileManager.default.fileExists(atPath: normal)), " +
                      "fullscreen=\(delegate.fullscreen()), visible=\(delegate.panel.isVisible), " +
                      "activeSpace=\(delegate.panel.isOnActiveSpace), mapped=\(onScreen())")
                check("widget returns as the foreign app leaves fullscreen",
                      FileManager.default.fileExists(atPath: normal) && onScreen(), true)
                delegate.model.preferences.config.hideFullscreen = false
            }
        }
        let failed = results.filter { $0["passed"] as? Bool == false }.count
        let report: [String:Any] = ["checks":results.count,"failed":failed,"results":results,"input":"injected pointer, real AppKit + SwiftUI geometry and real mouse event policy","scope":"No physical WindowServer click delivery assertion"]
        try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("results.json"),options:.atomic)
        NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate(); delegate.applicationWillTerminate(notification)
        UserDefaults(suiteName:suite)?.removePersistentDomain(forName:suite)
    }
}
@main struct WidgetHitTests {
    static func main() {
        let root = ProcessInfo.processInfo.environment["LINGMINDER_WIDGET_QA_ROOT"] ?? "/private/tmp/LingMinder-hit-qa"
        setenv("LINGMINDER_DATA", root + "/data", 1)
        setenv("LINGMINDER_PREFERENCES_SUITE","local.ling99.LingMinder.hit-qa.preferences",1)
        let app = NSApplication.shared
        let fixture = HitFixture(); app.delegate = fixture
        app.run()
    }
}
