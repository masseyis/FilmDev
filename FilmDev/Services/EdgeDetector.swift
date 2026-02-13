import UIKit
import Vision
import CoreImage

/// Detects rectangular photo edges in an image and performs perspective correction to produce
/// an axis-aligned, cropped result.
final class EdgeDetector {
    
    /// Detects the largest rectangle in the given image, applies perspective correction,
    /// and returns the cropped result. Falls back to returning the original image if no
    /// confident rectangle is found.
    static func detectAndCrop(_ image: UIImage) async -> UIImage {
        // IMPORTANT: Normalise EXIF orientation first — iPhone photos often have
        // orientation metadata that would cause Vision to detect in wrong coordinates.
        let normalised = image.normalised()
        guard let cgImage = normalised.cgImage else { return normalised }
        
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
            return normalised
        }
        
        guard let observation = request.results?.first else {
            print("EdgeDetector: No rectangle detected, returning original image")
            return normalised
        }
        
        return perspectiveCorrect(cgImage: cgImage, observation: observation) ?? normalised
    }
    
    /// Applies a perspective correction transform based on the detected rectangle corners,
    /// producing a de-skewed, axis-aligned crop.
    private static func perspectiveCorrect(cgImage: CGImage, observation: VNRectangleObservation) -> UIImage? {
        let ciImage = CIImage(cgImage: cgImage)
        let imageSize = ciImage.extent.size
        
        // Vision coordinates are normalized (0…1) with origin at bottom-left — convert to pixel coords
        let topLeft = CGPoint(
            x: observation.topLeft.x * imageSize.width,
            y: observation.topLeft.y * imageSize.height
        )
        let topRight = CGPoint(
            x: observation.topRight.x * imageSize.width,
            y: observation.topRight.y * imageSize.height
        )
        let bottomLeft = CGPoint(
            x: observation.bottomLeft.x * imageSize.width,
            y: observation.bottomLeft.y * imageSize.height
        )
        let bottomRight = CGPoint(
            x: observation.bottomRight.x * imageSize.width,
            y: observation.bottomRight.y * imageSize.height
        )
        
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgPoint: topLeft), forKey: "inputTopLeft")
        filter.setValue(CIVector(cgPoint: topRight), forKey: "inputTopRight")
        filter.setValue(CIVector(cgPoint: bottomLeft), forKey: "inputBottomLeft")
        filter.setValue(CIVector(cgPoint: bottomRight), forKey: "inputBottomRight")
        
        guard let outputCI = filter.outputImage else { return nil }
        
        let context = CIContext()
        guard let outputCG = context.createCGImage(outputCI, from: outputCI.extent) else { return nil }
        
        return UIImage(cgImage: outputCG)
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
