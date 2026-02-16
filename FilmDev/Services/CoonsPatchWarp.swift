import CoreImage

/// A custom Core Image warp kernel that implements a Generalized Coons Patch.
/// This allows warping an image based on four curved edges defined by quadratic Bezier curves.
final class CoonsPatchWarp {
    
    // MARK: - Metal Kernel
    
    // Note: We use a multi-line string for the Metal code.
    // In a real project, this might live in a .ci.metal file, but embedding it is easier here.
    // MARK: - Core Image Kernel Language (CIKL)
    
    // We are switching to CIKL (GLSL-subset) because runtime Metal compilation from string
    // is proving fragile ("Cannot find a valid stitchable Metal function").
    // CIKL is deprecated but reliably compiled at runtime for simple kernels.
    
    private static let kernelCode = """
    
    // Quadratic Bezier interpolation
    vec2 bezier(float t, vec2 p0, vec2 p1, vec2 c) {
        float t_inv = 1.0 - t;
        return (t_inv * t_inv) * p0 + (2.0 * t_inv * t) * c + (t * t) * p1;
    }
    
    // Generalized Coons Patch Warp
    // Returns the source coordinate (in pixels) for the given destination coordinate.
    kernel vec2 coonsPatchWarp(vec2 outputSize,
                               vec2 tl, vec2 tr, vec2 bl, vec2 br,
                               vec2 cTop, vec2 cBottom, vec2 cLeft, vec2 cRight) {
        
        // destCoord() returns the coordinate of the pixel currently being computed in the destination image.
        vec2 d = destCoord();
        
        // Normalize UV (0..1)
        vec2 uv = d / outputSize;
        
        // Flip Y? Core Image coords are bottom-left (0,0).
        // If our control points assume top-left origin (Vision/UIKit), we might need to flip.
        // But let's assume 'tl' means 'top-left' visually, which has higher Y in Quartz?
        // No, in Core Image/Quartz, (0,0) is bottom-left.
        // Vision returns normalized coords with (0,0) bottom-left (default) or top-left?
        // VNRectangleObservation: "The coordinates are normalized to the dimensions of the input image... (0,0) is lower-left."
        // So Vision matches Core Image.
        // So standard UV is correct.
        
        float u = uv.x;
        float v = uv.y;
        
        // 1. Bilinear interpolation of corners
        vec2 distBottom = mix(bl, br, u);
        vec2 distTop = mix(tl, tr, u);
        vec2 bilinear = mix(distBottom, distTop, v);
        
        // 2. Curved boundaries
        // Bottom edge: P(u, 0)
        vec2 pBottom = bezier(u, bl, br, cBottom);
        
        // Top edge: P(u, 1)
        vec2 pTop = bezier(u, tl, tr, cTop);
        
        // Left edge: P(0, v)
        vec2 pLeft = bezier(v, bl, tl, cLeft);
        
        // Right edge: P(1, v)
        vec2 pRight = bezier(v, br, tr, cRight);
        
        // 3. Coons Patch sum
        // P(u,v) = (1-v)*P(u,0) + v*P(u,1) + (1-u)*P(0,v) + u*P(1,v) - Bilinear(u,v)
        
        vec2 result = (1.0 - v) * pBottom + v * pTop + (1.0 - u) * pLeft + u * pRight - bilinear;
        
        return result;
    }
    """
    
    private static let kernel: CIWarpKernel? = {
        // Use standard CIWarpKernel(source:) for CIKL
        return CIWarpKernel(source: kernelCode)
    }()
    
    /// Applies the Coons Patch warp to the input image.
    /// - Parameters:
    ///   - input: The source image.
    ///   - outputSize: The desired size of the output image (cropped size).
    ///   - topLeft, topRight, etc: The corners and control points in SOURCE IMAGE COORDINATES (pixels).
    static func apply(
        input: CIImage,
        outputSize: CGSize,
        topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint,
        topControl: CGPoint, bottomControl: CGPoint, leftControl: CGPoint, rightControl: CGPoint
    ) -> CIImage? {
        guard let kernel = kernel else {
            print("CoonsPatchWarp: Kernel is nil, aborting")
            return nil
        }
        
        // Arguments
        // Note: We used float2 in Metal, so we pass CIVector(cgPoint:).
        let args: [Any] = [
            CIVector(x: CGFloat(outputSize.width), y: CGFloat(outputSize.height)), // outputSize
            CIVector(cgPoint: topLeft),
            CIVector(cgPoint: topRight),
            CIVector(cgPoint: bottomLeft),
            CIVector(cgPoint: bottomRight),
            CIVector(cgPoint: topControl),
            CIVector(cgPoint: bottomControl),
            CIVector(cgPoint: leftControl),
            CIVector(cgPoint: rightControl)
        ]
        
        // ROI Callback: Determines which part of the input is needed to render a rect of the output.
        // Since Coons Patch is a global warp, we essentially need the whole bounding box of the source points.
        // For simplicity, we can request the whole input image.
        let roiCallback: CIKernelROICallback = { index, destRect in
            return input.extent
        }
        
        return kernel.apply(
            extent: CGRect(origin: .zero, size: outputSize),
            roiCallback: roiCallback,
            image: input,
            arguments: args
        )
    }
}
