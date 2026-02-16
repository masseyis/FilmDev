import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Vision
import CoreImage

/// Detects rectangular photo edges in an image and performs perspective correction to produce
/// an axis-aligned, cropped result.
final class EdgeDetector {
    
    // MARK: - Detection
    
    /// Detects the largest rectangle in the image, returning a normalized Quad.
    /// Returns nil if no confident rectangle is found.
    /// - Note: Expects the image to be already normalized (orientation baked).
    static func detect(_ image: PlatformImage) async -> Quad? {
        guard let cgImage = image.cgImage else { return nil }
        
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 1
        request.minimumConfidence = 0.5
        request.minimumAspectRatio = 0.3
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.1
        
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        
        do {
            try handler.perform([request])
        } catch {
            print("EdgeDetector: Vision request failed — \(error.localizedDescription)")
            return nil
        }
        
        guard let observation = request.results?.first else {
            print("EdgeDetector: No rectangle detected")
            return nil
        }
        
        return Quad(observation: observation)
    }
    
    // MARK: - Cropping
    
    /// Applies perspective correction using the given quad, producing a cropped result.
    /// - Note: Expects the image to be already normalized (orientation baked).
    static func crop(_ image: PlatformImage, quad: Quad) -> PlatformImage {
        guard let cgImage = image.cgImage else { return image }
        
        let ciImage = CIImage(cgImage: cgImage)
        let imageSize = ciImage.extent.size
        // Convert normalized Quad points to pixel coordinates
        func toPixels(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * imageSize.width, y: p.y * imageSize.height)
        }
        
        let tl = toPixels(quad.topLeft)
        let tr = toPixels(quad.topRight)
        let bl = toPixels(quad.bottomLeft)
        let br = toPixels(quad.bottomRight)
        
        let cTop = toPixels(quad.controlPoint(for: .top))
        let cBottom = toPixels(quad.controlPoint(for: .bottom))
        let cLeft = toPixels(quad.controlPoint(for: .left))
        let cRight = toPixels(quad.controlPoint(for: .right))
        
        // Calculate output size based on average edge lengths
        func dist(_ p1: CGPoint, _ p2: CGPoint) -> CGFloat {
            hypot(p1.x - p2.x, p1.y - p2.y)
        }
        
        let avgWidth = (dist(tl, tr) + dist(bl, br)) / 2
        let avgHeight = (dist(tl, bl) + dist(tr, br)) / 2
        let outputSize = CGSize(width: avgWidth, height: avgHeight)
        
        guard let outputCI = CoonsPatchWarp.apply(
            input: ciImage,
            outputSize: outputSize,
            topLeft: tl, topRight: tr, bottomLeft: bl, bottomRight: br,
            topControl: cTop, bottomControl: cBottom, leftControl: cLeft, rightControl: cRight
        ) else {
            print("EdgeDetector: CoonsPatchWarp failed, returning original image")
            return image
        }
        
        
        let context = CIContext()
        guard let outputCG = context.createCGImage(outputCI, from: outputCI.extent) else { return image }
        
        return PlatformImage(cgImage: outputCG)
    }
    
    // MARK: - Convenience (backward compat)
    
    /// Detects and crops in one shot. Falls back to returning the original image.
    static func detectAndCrop(_ image: PlatformImage) async -> PlatformImage {
        guard let quad = await detect(image) else { return image }
        return crop(image, quad: quad)
    }
}
