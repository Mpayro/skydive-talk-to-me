import CoreGraphics

enum BubblePosition {
  static func screen(at point: CGPoint, frames: [CGRect]) -> Int? {
    frames.firstIndex { $0.contains(point) }
  }

  static func open(at point: CGPoint, in area: CGRect, size: CGSize) -> CGPoint {
    let above = point.y + 12
    let y = above + size.height <= area.maxY ? above : point.y - 12 - size.height
    return clamp(CGPoint(x: point.x - size.width / 2, y: y), to: area, size: size)
  }

  static func clamp(_ origin: CGPoint, to area: CGRect, size: CGSize) -> CGPoint {
    CGPoint(
      x: max(area.minX, min(origin.x, area.maxX - size.width)),
      y: max(area.minY, min(origin.y, area.maxY - size.height)))
  }
}
