import AppKit
import Portal

/// Move the entire rounded surface as one layer. Neither endpoint relays out
/// the field editor or moves the status glyph across windows.
final class MenuTransition {
    private var selection: AnyObject?
    private var revision = 0
    static let radius: CGFloat = 20

    func install(on item: NSStatusItem) {
        if #available(macOS 15, *) {
            selection = StatusItemSelection(item: item)
        }
    }

    func reveal(_ visible: Bool, in window: NSWindow, fresh: Bool = false,
                completion: @escaping @MainActor () -> Void = {}) {
        revision += 1
        let current = revision
        if #available(macOS 15, *), let selection = selection as? StatusItemSelection {
            selection.progress = visible ? 1 : 0
        }
        guard let surface = window.contentView?.subviews.first, let layer = surface.layer else {
            completion()
            return
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let pivot = surface.isFlipped ? -surface.bounds.height / 2 : surface.bounds.height / 2
        var compact = CATransform3DMakeTranslation(0, pivot, 0)
        compact = CATransform3DScale(compact, 0.78, 0.72, 1)
        compact = CATransform3DTranslate(compact, 0, -pivot, 0)
        if reduced { compact = CATransform3DIdentity }
        let from = fresh ? compact : (layer.presentation()?.transform ?? layer.transform)
        let opacity: Float = fresh ? 0 : (layer.presentation()?.opacity ?? layer.opacity)
        let end = visible ? CATransform3DIdentity : compact
        let duration = reduced ? 0.08 : (visible ? 0.27 : 0.17)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.async {
                guard self?.revision == current else { return }
                window.invalidateShadow()
                completion()
            }
        }
        layer.transform = end
        layer.opacity = visible ? 1 : 0
        let zoom = CABasicAnimation(keyPath: "transform")
        zoom.fromValue = NSValue(caTransform3D: from)
        zoom.toValue = NSValue(caTransform3D: end)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = layer.opacity
        let group = CAAnimationGroup()
        group.animations = [zoom, fade]
        group.duration = duration
        group.timingFunction = visible ? CAMediaTimingFunction(controlPoints: 0.18, 0.8, 0.28, 1)
                                       : CAMediaTimingFunction(name: .easeIn)
        layer.add(group, forKey: "panel")
        CATransaction.commit()
    }
}
