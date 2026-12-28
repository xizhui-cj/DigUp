import CoreGraphics

// swiftc Sources/DigUpApp/MenuPanelLayout.swift Tests/MenuPanelLayout/main.swift -o .dev/layout
for area in [CGRect(x: 0, y: 0, width: 1710, height: 1074),
             CGRect(x: -1280, y: 320, width: 1280, height: 720),
             CGRect(x: 0, y: -600, width: 700, height: 440)] {
    for x in [area.minX, area.midX, area.maxX] {
        let icon = CGRect(x: x - 16, y: area.maxY, width: 32, height: 24)
        let bar = MenuPanelLayout.frame(in: area, anchor: icon, height: 56)
        let panel = MenuPanelLayout.frame(in: area, anchor: icon, height: 480)
        precondition(area.contains(panel) && panel.contains(bar))
        precondition(panel.maxY == bar.maxY && bar.height == 56)
        precondition(panel.width == min(area.width - 20, 780))
        if x == area.midX { precondition(panel.midX == x) }
    }
}
print("9 placements passed")
