import AppKit
import Portal

/// Adapted from Portal 7.2.0 Experimental/MenuBar/PanelPresentation.swift.
/// The display link drives the entire live panel, including its AppKit glass.
final class MenuTransition: NSObject {
    private var selection: AnyObject?
    private var motion = MenuSpring()
    private var link: CADisplayLink?
    private var lastFrame: TimeInterval?
    private weak var surface: NSView?
    private var completion: (@MainActor () -> Void)?
    static let radius: CGFloat = 20

    func install(on item: NSStatusItem) {
        if #available(macOS 15, *) { selection = StatusItemSelection(item: item) }
    }

    func reveal(_ visible: Bool, in window: NSWindow, fresh: Bool = false,
                completion: @escaping @MainActor () -> Void = {}) {
        self.completion = completion
        surface = window.contentView?.subviews.first
        if fresh { motion = MenuSpring() }
        motion.animate(to: visible ? 1 : 0)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.value = motion.target
            motion.velocity = 0
        }
        render()
        if motion.settled { finish(); return }
        guard link == nil else { return }
        lastFrame = nil
        let driver = window.displayLink(target: self, selector: #selector(step(_:)))
        driver.add(to: .main, forMode: .common)
        link = driver
    }

    @objc private func step(_ link: CADisplayLink) {
        let previous = lastFrame ?? link.timestamp
        let now = max(previous, link.targetTimestamp)
        lastFrame = now
        motion.tick(now - previous)
        render()
        if motion.settled { finish() }
    }

    private func render() {
        guard let surface, let layer = surface.layer else { return }
        // Equivalent of .scaleEffect(scale, anchor: .top). Backing layers
        // can have a zero anchor. Compensate on both axes without moving
        // AppKit's frame, including when results grow during the spring.
        let scale = motion.scale
        let anchor = layer.anchorPoint
        let top: CGFloat = surface.superview?.isFlipped == true ? 0 : 1
        var transform = CATransform3DMakeScale(scale, scale, 1)
        transform.m41 = (0.5 - anchor.x) * layer.bounds.width * (1 - scale)
        transform.m42 = (top - anchor.y) * layer.bounds.height * (1 - scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        layer.opacity = Float(motion.opacity)
        if #available(macOS 15, *), let selection = selection as? StatusItemSelection {
            selection.progress = motion.progress
        }
        CATransaction.commit()
    }

    private func finish() {
        link?.invalidate()
        link = nil
        surface?.window?.invalidateShadow()
        let callback = completion
        completion = nil
        callback?()
    }
}
