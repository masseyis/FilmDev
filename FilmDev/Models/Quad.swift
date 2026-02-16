import Foundation
import CoreGraphics
import Vision

/// Represents a quadrilateral region defined by four corner points.
/// Coordinates are normalized (0…1) relative to the image, with origin at bottom-left
/// (matching Vision framework convention).
struct Quad: Equatable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomLeft: CGPoint
    var bottomRight: CGPoint
    
    /// Creates a Quad from a Vision rectangle observation.
    init(observation: VNRectangleObservation) {
        topLeft = observation.topLeft
        topRight = observation.topRight
        bottomLeft = observation.bottomLeft
        bottomRight = observation.bottomRight
    }
    
    var topCurveOffset: CGPoint = .zero
    var bottomCurveOffset: CGPoint = .zero
    var leftCurveOffset: CGPoint = .zero
    var rightCurveOffset: CGPoint = .zero
    
    /// Creates a Quad from explicit corner points (normalized 0…1, bottom-left origin).
    init(topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }
    
    /// Full-frame quad covering the entire image.
    static let fullFrame = Quad(
        topLeft: CGPoint(x: 0, y: 1),
        topRight: CGPoint(x: 1, y: 1),
        bottomLeft: CGPoint(x: 0, y: 0),
        bottomRight: CGPoint(x: 1, y: 0)
    )
    
    /// Converts normalized coordinates to pixel coordinates for a given image size.
    func pixelCoordinates(for size: CGSize) -> (topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint) {
        return (
            topLeft: CGPoint(x: topLeft.x * size.width, y: topLeft.y * size.height),
            topRight: CGPoint(x: topRight.x * size.width, y: topRight.y * size.height),
            bottomLeft: CGPoint(x: bottomLeft.x * size.width, y: bottomLeft.y * size.height),
            bottomRight: CGPoint(x: bottomRight.x * size.width, y: bottomRight.y * size.height)
        )
    }
    
    /// All four corners as an array (for iteration).
    var corners: [CGPoint] {
        [topLeft, topRight, bottomRight, bottomLeft]
    }
    
    /// Returns a new Quad with the specified corner updated.
    func withCorner(_ corner: Corner, at point: CGPoint) -> Quad {
        var q = self
        switch corner {
        case .topLeft: q.topLeft = point
        case .topRight: q.topRight = point
        case .bottomLeft: q.bottomLeft = point
        case .bottomRight: q.bottomRight = point
        }
        return q
    }
    
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }
    
    /// Returns the corner point for a given Corner enum value.
    func point(for corner: Corner) -> CGPoint {
        switch corner {
        case .topLeft: return topLeft
        case .topRight: return topRight
        case .bottomLeft: return bottomLeft
        case .bottomRight: return bottomRight
        }
    }
    
    /// Midpoint of the top edge.
    var topMid: CGPoint {
        CGPoint(x: (topLeft.x + topRight.x) / 2, y: (topLeft.y + topRight.y) / 2)
    }
    
    /// Midpoint of the bottom edge.
    var bottomMid: CGPoint {
        CGPoint(x: (bottomLeft.x + bottomRight.x) / 2, y: (bottomLeft.y + bottomRight.y) / 2)
    }
    
    /// Midpoint of the left edge.
    var leftMid: CGPoint {
        CGPoint(x: (topLeft.x + bottomLeft.x) / 2, y: (topLeft.y + bottomLeft.y) / 2)
    }
    
    /// Midpoint of the right edge.
    var rightMid: CGPoint {
        CGPoint(x: (topRight.x + bottomRight.x) / 2, y: (topRight.y + bottomRight.y) / 2)
    }
    
    enum Edge: CaseIterable {
        case top, bottom, left, right
    }
    
    /// Returns the midpoint for the given edge.
    func midpoint(for edge: Edge) -> CGPoint {
        switch edge {
        case .top: return topMid
        case .bottom: return bottomMid
        case .left: return leftMid
        case .right: return rightMid
        }
    }
    
    /// Moves an entire edge by a delta, returning a new Quad.
    func withEdgeMoved(_ edge: Edge, delta: CGPoint) -> Quad {
        var q = self
        switch edge {
        case .top:
            q.topLeft = CGPoint(x: topLeft.x + delta.x, y: topLeft.y + delta.y)
            q.topRight = CGPoint(x: topRight.x + delta.x, y: topRight.y + delta.y)
        case .bottom:
            q.bottomLeft = CGPoint(x: bottomLeft.x + delta.x, y: bottomLeft.y + delta.y)
            q.bottomRight = CGPoint(x: bottomRight.x + delta.x, y: bottomRight.y + delta.y)
        case .left:
            q.topLeft = CGPoint(x: topLeft.x + delta.x, y: topLeft.y + delta.y)
            q.bottomLeft = CGPoint(x: bottomLeft.x + delta.x, y: bottomLeft.y + delta.y)
        case .right:
            q.topRight = CGPoint(x: topRight.x + delta.x, y: topRight.y + delta.y)
            q.bottomRight = CGPoint(x: bottomRight.x + delta.x, y: bottomRight.y + delta.y)
        }
        return q
    }
    
    /// Clamps all corners to normalized 0…1 range.
    func clamped() -> Quad {
        func clamp(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
        }
        var q = Quad(
            topLeft: clamp(topLeft),
            topRight: clamp(topRight),
            bottomLeft: clamp(bottomLeft),
            bottomRight: clamp(bottomRight)
        )
        // Keep curve offsets as-is (they are relative deltas)
        q.topCurveOffset = topCurveOffset
        q.bottomCurveOffset = bottomCurveOffset
        q.leftCurveOffset = leftCurveOffset
        q.rightCurveOffset = rightCurveOffset
        return q
    }
    
    // MARK: - Curvature Logic
    
    /// Returns the UI handle position (midpoint of the curve) for a given edge.
    /// This is where the user drags.
    func curveMidpoint(for edge: Edge) -> CGPoint {
        let linearMid = midpoint(for: edge)
        switch edge {
        case .top: return CGPoint(x: linearMid.x + topCurveOffset.x, y: linearMid.y + topCurveOffset.y)
        case .bottom: return CGPoint(x: linearMid.x + bottomCurveOffset.x, y: linearMid.y + bottomCurveOffset.y)
        case .left: return CGPoint(x: linearMid.x + leftCurveOffset.x, y: linearMid.y + leftCurveOffset.y)
        case .right: return CGPoint(x: linearMid.x + rightCurveOffset.x, y: linearMid.y + rightCurveOffset.y)
        }
    }
    
    /// Returns the Quadratic Bezier control point for the edge.
    /// Derived from the curve midpoint (M) and endpoints (P0, P1).
    /// C = 2*M - 0.5*(P0 + P1)
    func controlPoint(for edge: Edge) -> CGPoint {
        let linearMid = midpoint(for: edge)
        let offset: CGPoint
        switch edge {
        case .top: offset = topCurveOffset
        case .bottom: offset = bottomCurveOffset
        case .left: offset = leftCurveOffset
        case .right: offset = rightCurveOffset
        }
        
        // M = linearMid + offset
        // C = linearMid + 2*offset
        return CGPoint(x: linearMid.x + 2 * offset.x, y: linearMid.y + 2 * offset.y)
    }
    
    /// Updates the curve offset based on a new handle position.
    func withCurveHandleMoved(_ edge: Edge, to newPoint: CGPoint) -> Quad {
        let linearMid = midpoint(for: edge)
        let newOffset = CGPoint(x: newPoint.x - linearMid.x, y: newPoint.y - linearMid.y)
        
        var q = self
        switch edge {
        case .top: q.topCurveOffset = newOffset
        case .bottom: q.bottomCurveOffset = newOffset
        case .left: q.leftCurveOffset = newOffset
        case .right: q.rightCurveOffset = newOffset
        }
        return q
    }
}
