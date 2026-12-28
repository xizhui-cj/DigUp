import CoreGraphics

enum MenuPanelLayout {
    static func frame(in area: CGRect, anchor: CGRect?, height: CGFloat) -> CGRect {
        let safe = area.insetBy(dx: 10, dy: 10)
        let width = min(780, safe.width)
        let height = min(height, safe.height)
        let center = anchor.flatMap { rect in
            area.minX...area.maxX ~= rect.midX && abs(rect.minY - area.maxY) < 80 ? rect.midX : nil
        } ?? area.midX
        let x = min(max(center - width / 2, safe.minX), safe.maxX - width)
        return CGRect(x: x.rounded(), y: safe.maxY - height, width: width, height: height)
    }
}
