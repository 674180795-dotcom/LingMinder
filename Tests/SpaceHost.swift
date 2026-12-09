import AppKit

// A separate ordinary application, so a fullscreen test cannot pass by joining
// a Space owned by LingMinder itself.
final class SpaceHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow?
    var commands: Timer?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 640, height: 420),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.delegate = self
        window.title = "LingMinder Space QA Host"
        window.collectionBehavior = [.fullScreenPrimary]
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { window.toggleFullScreen(nil) }
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        guard CommandLine.arguments.count > 1 else { return }
        let marker = URL(fileURLWithPath: CommandLine.arguments[1])
        try? Data().write(to: marker, options: .atomic)
        commands = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] timer in
            if FileManager.default.fileExists(atPath: marker.path + ".leave") {
                timer.invalidate()
                self?.window?.toggleFullScreen(nil)
            }
        }
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        let marker = URL(fileURLWithPath: CommandLine.arguments[1] + ".normal")
        try? Data().write(to: marker, options: .atomic)
    }
}

@main struct SpaceHostMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = SpaceHost()
        app.delegate = delegate
        app.run()
    }
}
