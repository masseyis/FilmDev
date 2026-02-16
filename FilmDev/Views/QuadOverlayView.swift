import SwiftUI

/// Interactive quad overlay for adjusting crop corners and edge midpoints.
/// Renders the quad outline on top of the original image with draggable handles.
struct QuadOverlayView: View {
    @Binding var quad: Quad
    let imageSize: CGSize
    
    // Handle size
    private let cornerRadius: CGFloat = 14
    private let edgeRadius: CGFloat = 10
    
    var body: some View {
        GeometryReader { geo in
            let frame = geo.size
            
            ZStack {
                // Dimmed mask outside the quad
                dimMask(in: frame)
                
                // Quad outline
                quadPath(in: frame)
                    .stroke(Color.yellow, lineWidth: 2)
                
                // Corner handles
                ForEach(Quad.Corner.allCases, id: \.self) { corner in
                    let pos = viewPosition(for: quad.point(for: corner), in: frame)
                    cornerHandle(at: pos)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let normalized = normalizedPosition(from: value.location, in: frame)
                                    quad = quad.withCorner(corner, at: normalized).clamped()
                                }
                        )
                }
                
                // Edge midpoint handles
                ForEach(Quad.Edge.allCases, id: \.self) { edge in
                    let pos = viewPosition(for: quad.midpoint(for: edge), in: frame)
                    edgeHandle(at: pos)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let current = quad.midpoint(for: edge)
                                    let newPos = normalizedPosition(from: value.location, in: frame)
                                    let delta = CGPoint(
                                        x: newPos.x - current.x,
                                        y: newPos.y - current.y
                                    )
                                    quad = quad.withEdgeMoved(edge, delta: delta).clamped()
                                }
                        )
                }
            }
        }
    }
    
    // MARK: - Coordinate Conversion
    
    /// Converts normalized quad coordinates (bottom-left origin) to view coordinates (top-left origin).
    private func viewPosition(for point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
    }
    
    /// Converts view coordinates (top-left origin) to normalized coordinates (bottom-left origin).
    private func normalizedPosition(from point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x / size.width, y: 1 - (point.y / size.height))
    }
    
    // MARK: - Drawing
    
    private func quadPath(in size: CGSize) -> Path {
        let tl = viewPosition(for: quad.topLeft, in: size)
        let tr = viewPosition(for: quad.topRight, in: size)
        let bl = viewPosition(for: quad.bottomLeft, in: size)
        let br = viewPosition(for: quad.bottomRight, in: size)
        
        var path = Path()
        path.move(to: tl)
        path.addLine(to: tr)
        path.addLine(to: br)
        path.addLine(to: bl)
        path.closeSubpath()
        return path
    }
    
    private func dimMask(in size: CGSize) -> some View {
        Canvas { ctx, canvasSize in
            // Full-frame dim
            let fullRect = CGRect(origin: .zero, size: canvasSize)
            ctx.fill(Path(fullRect), with: .color(.black.opacity(0.5)))
            
            // Clear inside quad
            let tl = viewPosition(for: quad.topLeft, in: canvasSize)
            let tr = viewPosition(for: quad.topRight, in: canvasSize)
            let bl = viewPosition(for: quad.bottomLeft, in: canvasSize)
            let br = viewPosition(for: quad.bottomRight, in: canvasSize)
            
            var quadPath = Path()
            quadPath.move(to: tl)
            quadPath.addLine(to: tr)
            quadPath.addLine(to: br)
            quadPath.addLine(to: bl)
            quadPath.closeSubpath()
            
            ctx.blendMode = .destinationOut
            ctx.fill(quadPath, with: .color(.white))
        }
        .allowsHitTesting(false)
    }
    
    private func cornerHandle(at position: CGPoint) -> some View {
        Circle()
            .fill(Color.yellow)
            .frame(width: cornerRadius * 2, height: cornerRadius * 2)
            .overlay(
                Circle()
                    .stroke(Color.white, lineWidth: 2)
            )
            .shadow(color: .black.opacity(0.5), radius: 4)
            .position(position)
    }
    
    private func edgeHandle(at position: CGPoint) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: edgeRadius * 2, height: edgeRadius * 2)
            .overlay(
                Circle()
                    .stroke(Color.yellow, lineWidth: 1.5)
            )
            .shadow(color: .black.opacity(0.3), radius: 3)
            .position(position)
    }
}
