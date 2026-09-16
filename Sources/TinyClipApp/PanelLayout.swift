import CoreGraphics

/// Where the floating panels go: bottom right, like the screenshot thumbnail, then upwards,
/// then a new column to the left.
enum PanelLayout {
    static let gap: CGFloat = 12

    /// A panel keeps its place as long as it still fits there, so a button never moves
    /// from under the pointer when another panel closes. Panels are listed oldest first.
    static func arrange(_ panels: [(size: CGSize, current: CGPoint?)], in area: CGRect) -> [CGRect] {
        var placed: [CGRect] = []
        for panel in panels {
            let current = panel.current.map { CGRect(origin: $0, size: panel.size) }
            if let current, isFree(current, in: area, among: placed) {
                placed.append(current)
            } else {
                placed.append(firstFree(panel.size, in: area, among: placed))
            }
        }
        return placed
    }

    private static func firstFree(_ size: CGSize, in area: CGRect, among placed: [CGRect]) -> CGRect {
        let corner = CGRect(x: area.maxX - size.width, y: area.minY, width: size.width, height: size.height)
        let heights = ([area.minY] + placed.map { $0.maxY + gap }).sorted()
        for x in stride(from: corner.minX, through: area.minX, by: -(size.width + gap)) {
            for y in heights {
                let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
                if isFree(frame, in: area, among: placed) { return frame }
            }
        }
        return corner
    }

    private static func isFree(_ frame: CGRect, in area: CGRect, among placed: [CGRect]) -> Bool {
        area.contains(frame) && !placed.contains { $0.insetBy(dx: 1 - gap, dy: 1 - gap).intersects(frame) }
    }
}
