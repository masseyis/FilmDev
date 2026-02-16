import UIKit
import Vision
import CoreImage

/// Detects rectangular photo edges in an image and performs perspective correction to produce
/// an axis-aligned, cropped result.
final class EdgeDetector {
    
    // MARK: - Detection
    
    /// Detects the largest rectangle in the image, returning a normalized Quad.
    /// Returns nil if no confident rectangle is found.
    static func detect(_ image: UIImage) async -> Quad? {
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
    static func crop(_ image: UIImage, quad: Quad) -> UIImage {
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
        
        return UIImage(cgImage: outputCG)
    }
    
    // MARK: - Convenience (backward compat)
    
    /// Detects and crops in one shot. Falls back to returning the original image.
    static func detectAndCrop(_ image: UIImage) async -> UIImage {
        let normalised = image.normalised()
        guard let quad = await detect(normalised) else { return normalised }
        return crop(normalised, quad: quad)
    }
}

// MARK: - UIImage Orientation Normalisation

extension UIImage {
    /// Returns a copy of the image with EXIF orientation baked into the pixel data.
    /// This ensures Vision, Core Image, and CGImage all see consistent coordinates.
    func normalised() -> UIImage {
        guard imageOrientation != .up else { return self }
        
        UIGraphicsBeginImageContextWithOptions(size, false, scale)
        draw(in: CGRect(origin: .zero, size: size))
        let normalised = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        return normalised ?? self
    }
}
