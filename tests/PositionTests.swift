import CoreGraphics

@main enum TestPositions {
  static func main() {
    let areas = [
      CGRect(x: -1920, y: 421, width: 1920, height: 1080),
      CGRect(x: 0, y: 64, width: 1728, height: 1020),
      CGRect(x: 1728, y: 335, width: 1920, height: 1080),
    ]
    for (idx, area) in areas.enumerated() {
      for x in [area.minX, area.minX + 10, area.midX, area.maxX - 1] {
        for y in [area.minY, area.midY, area.maxY - 1] {
          let pointer = CGPoint(x: x, y: y)
          precondition(BubblePosition.screen(at: pointer, frames: areas) == idx)
          for size in [
            CGSize(width: 300, height: 54), CGSize(width: 120, height: 54),
            CGSize(width: 450, height: 360),
          ] {
            let pos = BubblePosition.open(at: pointer, in: area, size: size)
            let frame = CGRect(origin: pos, size: size)
            precondition(area.contains(frame) && !frame.contains(pointer))
          }
        }
      }
    }
    print("OK · 108 posiciones en las tres pantallas, incluidos bordes y esquinas")
  }
}
