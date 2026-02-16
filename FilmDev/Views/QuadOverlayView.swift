import SwiftUI

/// Interactive quad overlay for adjusting crop corners and edge midpoints.
/// Renders the quad outline on top of the original image with draggable handles.
struct QuadOverlayView: View {
    @Binding var quad: Quad
    let image: PlatformImage
    let imageSize: CGSize
    
    // Interaction State
    @State private var dragLocation: CGPoint? = nil
    @State private var dragOffset: CGSize = .zero 
    
    // Magnifier Config
    private let magnification: CGFloat = 2.0
    private let loupeSize: CGFloat = 100
    private let loupeOffset: CGFloat = -80 // Above finger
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
                                    dragLocation = value.location
                                }
                                .onEnded { _ in
                                    dragLocation = nil
                                }
                        )
                }
                
                // Edge midpoint handles (Curve adjustment)
                ForEach(Quad.Edge.allCases, id: \.self) { edge in
                    let pos = viewPosition(for: quad.curveMidpoint(for: edge), in: frame)
                    edgeHandle(at: pos)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let newPos = normalizedPosition(from: value.location, in: frame)
                                    quad = quad.withCurveHandleMoved(edge, to: newPos).clamped()
                                    dragLocation = value.location
                                }
                                .onEnded { _ in
                                    dragLocation = nil
                                }
                        )
                }
                
                // Magnifier Overlay
                if let loc = dragLocation {
                    MagnifierView(
                        image: image,
                        location: loc, // View coordinates
                        viewSize: frame,
                        magnification: magnification,
                        size: loupeSize
                    )
                    .position(x: loc.x, y: loc.y + loupeOffset)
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
        
        // Control points for the curves
        let cTop = viewPosition(for: quad.controlPoint(for: .top), in: size)
        let cBottom = viewPosition(for: quad.controlPoint(for: .bottom), in: size)
        let cLeft = viewPosition(for: quad.controlPoint(for: .left), in: size)
        let cRight = viewPosition(for: quad.controlPoint(for: .right), in: size)
        
        var path = Path()
        path.move(to: tl)
        path.addQuadCurve(to: tr, control: cTop)
        path.addQuadCurve(to: br, control: cRight)
        path.addQuadCurve(to: bl, control: cBottom)
        path.addQuadCurve(to: tl, control: cLeft)
        path.closeSubpath()
        return path
    }
    
    private func dimMask(in size: CGSize) -> some View {
        Canvas { ctx, canvasSize in
            // Full-frame dim
            let fullRect = CGRect(origin: .zero, size: canvasSize)
            ctx.fill(Path(fullRect), with: .color(.black.opacity(0.5)))
            
            // Clear inside quad
            // Clear inside quad
            let tl = viewPosition(for: quad.topLeft, in: canvasSize)
            let tr = viewPosition(for: quad.topRight, in: canvasSize)
            let bl = viewPosition(for: quad.bottomLeft, in: canvasSize)
            let br = viewPosition(for: quad.bottomRight, in: canvasSize)
            
            let cTop = viewPosition(for: quad.controlPoint(for: .top), in: canvasSize)
            let cBottom = viewPosition(for: quad.controlPoint(for: .bottom), in: canvasSize)
            let cLeft = viewPosition(for: quad.controlPoint(for: .left), in: canvasSize)
            let cRight = viewPosition(for: quad.controlPoint(for: .right), in: canvasSize)
            
            var quadPath = Path()
            quadPath.move(to: tl)
            quadPath.addQuadCurve(to: tr, control: cTop)
            quadPath.addQuadCurve(to: br, control: cRight)
            quadPath.addQuadCurve(to: bl, control: cBottom)
            quadPath.addQuadCurve(to: tl, control: cLeft)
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

// MARK: - Magnifier View

struct MagnifierView: View {
    let image: PlatformImage
    let location: CGPoint // In view coordinates
    let viewSize: CGSize
    let magnification: CGFloat
    let size: CGFloat
    
    var body: some View {
        ZStack {
            // Render the image scaled up
            // We need to calculate which part of the image to show.
            // location is in view coords.
            // normalized location:
            let u = location.x / viewSize.width
            let v = location.y / viewSize.height
            
            Image(platformImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: viewSize.width * magnification, height: viewSize.height * magnification)
                .offset(
                    x: (viewSize.width / 2 - location.x) * magnification,
                    y: (viewSize.height / 2 - location.y) * magnification
                )
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(
                Circle().stroke(Color.white, lineWidth: 2)
            )
            .shadow(radius: 4)
            
            // Crosshair
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .thin))
                .foregroundStyle(.white.opacity(0.7))
        }
        .frame(width: size, height: size)
    }
}
