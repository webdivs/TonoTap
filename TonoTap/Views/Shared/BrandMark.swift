import SwiftUI

/// The TonoTap mark: a round sound pulse whose open side turns into two lines
/// of text. Drawn in code, so it needs no bundled image. The geometry matches
/// `Resources/AppIcon.svg` (a 1024 canvas with an 824 tile inset by 100).
struct BrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).fill(Self.tile)
            BrandMarkRing().fill(Self.ring)
            BrandMarkLines().fill(Self.lines)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let tile = Color(red: 0.125, green: 0.125, blue: 0.149)  // #202026
    private static let ring = Color(red: 1.0, green: 0.945, blue: 0.855)  // #FFF1DA
    private static let lines = Color(red: 0.176, green: 0.831, blue: 0.749)  // #2DD4BF
}

/// Maps icon-canvas coordinates (the 824 tile starts at 100,100) into a rect.
private struct IconCanvas {
    let rect: CGRect
    private var scale: CGFloat { rect.width / 824 }
    var center: CGPoint { point(512, 512) }
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + (x - 100) * scale, y: rect.minY + (y - 100) * scale)
    }
    func length(_ value: CGFloat) -> CGFloat { value * scale }
}

// Angles below are in screen space (0 = right, 90 = down). SwiftUI's
// `clockwise` flag is inverted in that space: `false` draws clockwise on screen.

/// The open ring: outer radius 260, inner radius 150, open to the right.
private struct BrandMarkRing: Shape {
    func path(in rect: CGRect) -> Path {
        let canvas = IconCanvas(rect: rect)
        var path = Path()
        path.move(to: canvas.point(724.368, 362))
        path.addLine(to: canvas.point(512, 362))
        path.addArc(
            center: canvas.center, radius: canvas.length(150),
            startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        path.addLine(to: canvas.point(724.368, 662))
        path.addArc(
            center: canvas.center, radius: canvas.length(260),
            startAngle: .degrees(35.234), endAngle: .degrees(-35.234), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// The two text lines that fill the ring's opening and follow its outer edge.
private struct BrandMarkLines: Shape {
    func path(in rect: CGRect) -> Path {
        let canvas = IconCanvas(rect: rect)
        var path = Path()
        // Upper line.
        path.move(to: canvas.point(562.438, 412))
        path.addLine(to: canvas.point(752, 412))
        path.addArc(
            center: canvas.center, radius: canvas.length(260),
            startAngle: .degrees(-22.620), endAngle: .degrees(-5.518), clockwise: false)
        path.addLine(to: canvas.point(621.174, 487))
        path.addArc(
            center: canvas.center, radius: canvas.length(112),
            startAngle: .degrees(-12.898), endAngle: .degrees(-63.234), clockwise: true)
        path.closeSubpath()
        // Lower line (mirror of the upper one).
        path.move(to: canvas.point(621.174, 537))
        path.addLine(to: canvas.point(770.795, 537))
        path.addArc(
            center: canvas.center, radius: canvas.length(260),
            startAngle: .degrees(5.518), endAngle: .degrees(22.620), clockwise: false)
        path.addLine(to: canvas.point(562.438, 612))
        path.addArc(
            center: canvas.center, radius: canvas.length(112),
            startAngle: .degrees(63.234), endAngle: .degrees(12.898), clockwise: true)
        path.closeSubpath()
        return path
    }
}
