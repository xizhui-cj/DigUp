import AppKit
import Portal
import SwiftUI

/// The two hosting views live in separate windows. Keep the driver on the status item.
@Observable final class MenuTransition {
    var namespace: Namespace.ID?
    var image = StatusIcon.image(progress: nil)
    var progress: CGFloat = 0

    func reveal(_ visible: Bool, duration: TimeInterval) {
        withAnimation(.easeInOut(duration: duration)) {
            progress = visible ? 1 : 0
        }
    }
}

@available(macOS 15, *)
private struct MenuSource: View {
    let transition: MenuTransition
    @Namespace private var icon

    var body: some View {
        Image(nsImage: transition.image)
            .renderingMode(.template)
            .frame(width: 18, height: 18)
            .sharedElementSource(id: "search", in: icon, hidesWhilePresented: false)
            .sharedElementTransition(progress: transition.progress, in: icon, boundary: .screen)
            .onAppear { transition.namespace = icon }
    }
}

private final class ButtonContent<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension MenuTransition {
    func install(in button: NSStatusBarButton) {
        guard #available(macOS 15, *) else { return }
        let host = ButtonContent(rootView: MenuSource(transition: self))
        host.sizingOptions = []
        host.frame = button.bounds
        host.autoresizingMask = [.width, .height]
        button.addSubview(host)
    }
}

extension View {
    @ViewBuilder func searchDestination(_ transition: MenuTransition) -> some View {
        if #available(macOS 15, *), let namespace = transition.namespace {
            sharedElementDestination(id: "search", in: namespace)
        } else {
            self
        }
    }
}
