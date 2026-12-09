import AppKit
import Combine

// Screen-space painted controls, excluding shadows, layout padding and scroll overflow.
struct WidgetHitRegion {
    var rect: NSRect
    var radius: CGFloat
    var tension: CGFloat = 0
    var clip: NSRect?
    func contains(_ point: NSPoint) -> Bool {
        guard rect.width > 0, rect.height > 0, rect.contains(point), clip?.contains(point) != false else { return false }
        if tension <= 0 { return NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).contains(point) }
        let r = min(rect.height/2,radius), bend = min(rect.height*10/34,tension)
        let path = CGMutablePath()
        path.move(to:NSPoint(x:rect.minX+r,y:rect.minY))
        path.addQuadCurve(to:NSPoint(x:rect.maxX-r,y:rect.minY),control:NSPoint(x:rect.midX,y:rect.minY+bend))
        path.addQuadCurve(to:NSPoint(x:rect.maxX,y:rect.minY+r),control:NSPoint(x:rect.maxX,y:rect.minY))
        path.addLine(to:NSPoint(x:rect.maxX,y:rect.maxY-r))
        path.addQuadCurve(to:NSPoint(x:rect.maxX-r,y:rect.maxY),control:NSPoint(x:rect.maxX,y:rect.maxY))
        path.addQuadCurve(to:NSPoint(x:rect.minX+r,y:rect.maxY),control:NSPoint(x:rect.midX,y:rect.maxY-bend))
        path.addQuadCurve(to:NSPoint(x:rect.minX,y:rect.maxY-r),control:NSPoint(x:rect.minX,y:rect.maxY))
        path.addLine(to:NSPoint(x:rect.minX,y:rect.minY+r))
        path.addQuadCurve(to:NSPoint(x:rect.minX+r,y:rect.minY),control:NSPoint(x:rect.minX,y:rect.minY))
        path.closeSubpath(); return path.contains(point)
    }
}

// The logical footprint retains the old position convention. Canvas padding is
// exclusively for drawing and never contributes to saved coordinates or hit tests.
final class WidgetCanvas: ObservableObject {
    static let margin: CGFloat = 64
    @Published private(set) var width: CGFloat = 100
    @Published private(set) var drawingWidth: CGFloat = 100
    @Published private(set) var timeHintAbove = false
    private(set) var settlement: UUID?
    var changed: (() -> Void)?
    func update(_ value: CGFloat) {
        let next = max(76,value)
        guard width != next else { return }
        width = next
        drawingWidth = settlement == nil ? next : max(drawingWidth,next)
        changed?()
    }
    @discardableResult func hold(for target: CGFloat) -> UUID {
        let token = UUID(); settlement = token
        drawingWidth = max(drawingWidth,width,target)
        changed?(); return token
    }
    func complete(_ token: UUID) {
        guard settlement == token else { return }
        settlement = nil; drawingWidth = width; changed?()
    }
    func cancelSettlement() {
        settlement = nil; drawingWidth = width; changed?()
    }
    func placeTimeHint(above: Bool) {
        if timeHintAbove != above { timeHintAbove = above }
    }
    static func normalizedOrigin(_ rect: NSRect, within screen: NSRect) -> NSPoint {
        NSPoint(x:min(1,max(0,(rect.minX-screen.minX)/max(1,screen.width-rect.width))),
                y:min(1,max(0,(rect.minY-screen.minY)/max(1,screen.height-rect.height))))
    }
    static func clampedOrigin(_ origin: NSPoint, size: NSSize, within screen: NSRect) -> NSPoint {
        NSPoint(x:min(max(screen.minX,screen.maxX-size.width),max(screen.minX,origin.x)),
                y:min(max(screen.minY,screen.maxY-size.height),max(screen.minY,origin.y)))
    }
}

struct WidgetPlacement {
    static let canvasHeight: CGFloat = 118
    static let contentPadding: CGFloat = 18
    static let entryHeight: CGFloat = 34
    static let ringsHeight: CGFloat = 44

    let usable: NSRect
    let logicalSize: NSSize
    let scale: CGFloat
    let hasRings: Bool

    // The centered row may take the canvas padding offscreen. Keep room for
    // cancel badges even when they are hidden so hovering cannot move the row.
    var originBounds: NSRect {
        let horizontalPadding = Self.contentPadding * scale
        let rowHeight = (hasRings ? Self.ringsHeight : Self.entryHeight) * scale
        let verticalPadding = max(0, (logicalSize.height - rowHeight) / 2)
        return usable.insetBy(dx: -horizontalPadding, dy: -verticalPadding)
    }
    func timeHintGoesAbove(at origin: NSPoint) -> Bool {
        let controlBottom = origin.y + (logicalSize.height - Self.entryHeight * scale) / 2
        return controlBottom - usable.minY < 28 * scale
    }
    func clamp(_ origin: NSPoint) -> NSPoint {
        WidgetCanvas.clampedOrigin(origin, size: logicalSize, within: originBounds)
    }
    func restore(_ normalized: NSPoint, legacyFrame: NSRect? = nil) -> NSPoint {
        let bounds = legacyFrame ?? originBounds
        return clamp(NSPoint(
            x: bounds.minX + normalized.x * max(0, bounds.width - logicalSize.width),
            y: bounds.minY + normalized.y * max(0, bounds.height - logicalSize.height)
        ))
    }
    func normalize(_ logical: NSRect) -> NSPoint {
        WidgetCanvas.normalizedOrigin(logical, within: originBounds)
    }

    static func usableFrame(frame: NSRect, visible: NSRect, safe: NSEdgeInsets) -> NSRect {
        let unobscured = NSRect(x: frame.minX + safe.left, y: frame.minY + safe.bottom,
                                width: frame.width - safe.left - safe.right,
                                height: frame.height - safe.top - safe.bottom)
        let usable = visible.intersection(unobscured)
        return usable.isEmpty ? unobscured : usable
    }
}

extension NSScreen {
    var widgetUsableFrame: NSRect {
        WidgetPlacement.usableFrame(frame: frame, visible: visibleFrame, safe: safeAreaInsets)
    }
    var widgetDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    static func widgetScreen(for id: UInt32) -> NSScreen? {
        screens.first { $0.widgetDisplayID == id } ?? screens.first
    }
}
