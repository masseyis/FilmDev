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
    static func detect(_ image: PlatformImage) async -> Quad? {
        let normalised = image.normalised()
        guard let cgImage = normalised.cgImage else { return nil }
        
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
    static func crop(_ image: PlatformImage, quad: Quad) -> PlatformImage {
        let normalised = image.normalised()
        guard let cgImage = normalised.cgImage else { return normalised }
        
        let ciImage = CIImage(cgImage: cgImage)
        let imageSize = ciImage.extent.size
        let px = quad.pixelCoordinates(for: imageSize)
        
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return normalised }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgPoint: px.topLeft), forKey: "inputTopLeft")
        filter.setValue(CIVector(cgPoint: px.topRight), forKey: "inputTopRight")
        filter.setValue(CIVector(cgPoint: px.bottomLeft), forKey: "inputBottomLeft")
        filter.setValue(CIVector(cgPoint: px.bottomRight), forKey: "inputBottomRight")
        
        guard let outputCI = filter.outputImage else { return normalised }
        
        let context = CIContext()
        guard let outputCG = context.createCGImage(outputCI, from: outputCI.extent) else { return normalised }
        
        return PlatformImage(cgImage: outputCG)
    }
    
    // MARK: - Convenience (backward compat)
    
    /// Detects and crops in one shot. Falls back to returning the original image.
    static func detectAndCrop(_ image: PlatformImage) async -> PlatformImage {
        let normalised = image.normalised()
        guard let quad = await detect(normalised) else { return normalised }
        return crop(normalised, quad: quad)
    }
}
