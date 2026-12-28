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
        // Translate in the superview's coordinates. AppKit backing layers may
        // have a (0, 0) anchor, so scaling them would pull the panel to the left.
        let distance = min(42, surface.bounds.height * 0.55)
        let above = surface.superview?.isFlipped == true ? -distance : distance
        let compact = CATransform3DMakeTranslation(0, reduced ? 0 : above, 0)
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
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = NSValue(caTransform3D: from)
        slide.toValue = NSValue(caTransform3D: end)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = layer.opacity
        let group = CAAnimationGroup()
        slide.duration = duration
        fade.duration = duration
        group.animations = [slide, fade]
        group.duration = duration
        group.timingFunction = visible ? CAMediaTimingFunction(controlPoints: 0.18, 0.8, 0.28, 1)
                                       : CAMediaTimingFunction(name: .easeIn)
        layer.add(group, forKey: "panel")
        CATransaction.commit()
    }
}
