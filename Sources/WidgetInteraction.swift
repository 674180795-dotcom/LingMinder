import AppKit
import SwiftUI

enum WidgetPhase { case idle, primed, pulling, editing, moving }
final class WidgetInteraction: ObservableObject {
    @Published var phase: WidgetPhase = .idle
    @Published private(set) var moveOrigin: WidgetPhase?
    var contentPhase: WidgetPhase { phase == .moving ? (moveOrigin ?? .idle) : phase }
    func beginMoving() { guard phase != .moving else { return }; moveOrigin = phase; phase = .moving }
    func endMoving() { let origin = moveOrigin ?? .idle; phase = origin; moveOrigin = nil }
    @Published var entryVisible = true
    @Published var hovered: UUID?
    var menuOpen = false
    var holdPrimeForUITest = false
    var entry = HoverGeometry()
    var group = HoverGeometry()
    var creation = HoverGeometry()
    var activeViewport = HoverGeometry()
    var rings: [UUID:HoverGeometry] = [:]
    var ringBodies: [UUID:HoverGeometry] = [:]
    var badges: [UUID:HoverGeometry] = [:]
    weak var model: AppModel?
    private var timer: Timer?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var outsideSince: Date?
    private var ringOutsideSince: Date?
    init(model: AppModel) {
        self.model = model
        timer = Timer.scheduledTimer(withTimeInterval:0.03,repeats:true) { [weak self] _ in self?.poll() }
        if let timer { RunLoop.main.add(timer,forMode:.common) }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching:.mouseMoved) { [weak self] _ in self?.poll() }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching:.mouseMoved) { [weak self] event in self?.poll(); return event }
    }
    deinit {
        timer?.invalidate()
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
    }
    var hitRegions: [WidgetHitRegion] {
        var regions = [entryVisible ? entry.hitRegion : nil, creation.hitRegion].compactMap { $0 }
        if let viewport = activeViewport.screenRect {
            for item in model?.active ?? [] {
                for geometry in [ringBodies[item.id], hovered == item.id ? badges[item.id] : nil].compactMap({ $0 }) {
                    if var region = geometry.hitRegion { region.clip = viewport; regions.append(region) }
                }
            }
        }
        return regions
    }
    func containsMousePoint(_ point: NSPoint) -> Bool { hitRegions.contains { $0.contains(point) } }
    func updateMouseHandling() {
        guard let panel = group.view?.window as? WidgetPanel else { return }
        panel.ignoresMouseEvents = !panel.hasMouseCapture && !containsMousePoint(NSEvent.mouseLocation)
    }
    private func poll() {
        guard let model else { return }
        let point = NSEvent.mouseLocation
        let entryRect = entry.screenRect
        let active = Set(model.active.map(\.id)); rings = rings.filter { active.contains($0.key) }
        ringBodies = ringBodies.filter { active.contains($0.key) }; badges = badges.filter { active.contains($0.key) }
        let ring = rings.first { $0.value.screenRect?.insetBy(dx:-5,dy:-5).contains(point) == true }
        if let ring, !menuOpen, phase != .moving, phase != .pulling {
            ringOutsideSince = nil
            if hovered != ring.key { hovered = ring.key; if let item = model.active.first(where:{$0.id == ring.key}), let rect = ring.value.screenRect { model.hoverItem?(item,rect) } }
        } else if hovered != nil {
            if ringOutsideSince == nil { ringOutsideSince = Date() }
            if Date().timeIntervalSince(ringOutsideSince!) >= 0.12 { hovered = nil; model.hoverItem?(nil,nil) }
        }
        let proximity = 12 * (entryRect?.height ?? 34)/34
        let nearEntry = entryRect.map { $0.insetBy(dx:-proximity,dy:-proximity).contains(point) } ?? false
        let inside = nearEntry || ring != nil || containsMousePoint(point)
        if model.settingsOpen || inside || menuOpen || model.widgetMenuOpen || (widgetUITestProfile && holdPrimeForUITest) || phase == .editing || phase == .pulling || phase == .moving {
            outsideSince = nil
            model.proximityChanged?(true)
            if !entryVisible { entryVisible = true }
            if phase == .idle && nearEntry { phase = .primed }
        } else {
            if outsideSince == nil { outsideSince = Date() }
            if Date().timeIntervalSince(outsideSince!) >= 0.8 {
                model.proximityChanged?(false)
                if phase == .primed { phase = .idle }
                let visible = model.preferences.config.alwaysVisible || model.widgetRevealUntil > Date()
                if entryVisible != visible { entryVisible = visible }
            }
        }
        updateMouseHandling()
    }
}
// The same fixed native hit surface owns click and drag, including the protruding badge.
struct WidgetSurface: NSViewRepresentable {
    let model: AppModel
    let interaction: WidgetInteraction
    let geometry: HoverGeometry
    var label: String = ""
    var radius: CGFloat = 0
    var click: (NSPoint,NSRect) -> Void
    func makeNSView(context: Context) -> WidgetSurfaceView { let v = WidgetSurfaceView(); updateNSView(v,context:context); return v }
    func updateNSView(_ v: WidgetSurfaceView, context: Context) { geometry.view = v; geometry.radius = radius; v.model = model; v.interaction = interaction; v.click = click; v.setAccessibilityLabel(label) }
}
final class WidgetSurfaceView: HoverAnchorView {
    weak var model: AppModel?
    weak var interaction: WidgetInteraction?
    var click: ((NSPoint,NSRect)->Void)?
    private var down: NSPoint?
    private var original: NSRect = .zero
    private weak var originalResponder: NSResponder?
    private var dragged = false
    private var dragDisplayID: UInt32?
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { guard let window else { return false }; click?(NSPoint(x:bounds.midX,y:bounds.midY),window.convertToScreen(convert(bounds,to:nil))); return true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let panel = window as? WidgetPanel else { return }
        down = panel.convertPoint(toScreen: event.locationInWindow)
        original = panel.logicalFrame
        dragDisplayID = panel.screen?.widgetDisplayID
        dragged = false
        originalResponder = panel.firstResponder
    }
    override func mouseDragged(with event: NSEvent) {
        guard let down, let panel = window as? WidgetPanel, let interaction,
              interaction.contentPhase != .pulling else { return }
        let point = NSEvent.mouseLocation
        let dx = point.x - down.x, dy = point.y - down.y
        if !dragged && hypot(dx, dy) <= 4 { return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) })
                ?? NSScreen.widgetScreen(for: dragDisplayID ?? 0) else { return }
        dragDisplayID = screen.widgetDisplayID
        dragged = true
        panel.isDraggingWidget = true
        interaction.beginMoving()
        model?.hoverItem?(nil, nil)
        let placement = panel.placement(on: screen)
        let origin = placement.clamp(NSPoint(x: original.minX + dx, y: original.minY + dy))
        panel.canvas?.placeTimeHint(above: placement.timeHintGoesAbove(at: origin))
        panel.setFrameOrigin(NSPoint(x: origin.x - panel.drawingInset, y: origin.y))
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, down != nil {
            down = nil
            if dragged {
                (window as? WidgetPanel)?.isDraggingWidget = false
                interaction?.endMoving()
                model?.configurationChanged?()
            }
            dragged = false
        }
        super.viewWillMove(toWindow: newWindow)
    }
    override func mouseUp(with event: NSEvent) {
        guard down != nil, let panel = window as? WidgetPanel, let model, let interaction else { return }
        if dragged { mouseDragged(with: event) }
        down = nil
        guard dragged else {
            click?(convert(event.locationInWindow, from: nil), panel.convertToScreen(convert(bounds, to: nil)))
            return
        }
        panel.isDraggingWidget = false
        interaction.endMoving()
        if let screen = NSScreen.widgetScreen(for: dragDisplayID ?? 0) {
            let normalized = panel.placement(on: screen).normalize(panel.logicalFrame)
            var config = model.preferences.config
            config.customX = normalized.x
            config.customY = normalized.y
            config.position = "custom"
            config.customPlacementVersion = 2
            config.displayID = screen.widgetDisplayID
            model.preferences.config = config
        }
        if let originalResponder { panel.makeFirstResponder(originalResponder) }
    }
}
