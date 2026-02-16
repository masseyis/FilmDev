import SwiftUI
import CoreImage

/// Represents a single film negative that has been processed into a positive image.
/// Stores intermediate results so the user can re-edit crop or levels.
struct ProcessedImage: Identifiable {
    let id = UUID()
    
    /// Original captured/imported image (orientation-normalized).
    let originalImage: UIImage
    
    /// Auto-detected crop quad from Vision (nil if no rectangle found).
    let detectedQuad: Quad?
    
    /// Currently active crop quad (starts as detectedQuad, user can adjust).
    var activeQuad: Quad?
    
    /// Image after perspective correction (cropped).
    var croppedImage: UIImage
    
    /// Auto-detected shadow clip point (0–255).
    let autoShadow: Int
    
    /// Auto-detected highlight clip point (0–255).
    let autoHighlight: Int
    
    /// User-adjusted shadow clip (nil = use auto).
    var customShadow: Int?
    
    /// User-adjusted highlight clip (nil = use auto).
    var customHighlight: Int?
    
    /// Final processed image.
    var processedImage: UIImage
    
    let dateProcessed: Date = Date()
    
    /// Whether this image has been saved to the camera roll.
    var isSaved: Bool = false
    
    /// Current rotation in 90° increments (0, 1, 2, 3 = 0°, 90°, 180°, 270°).
    var rotationSteps: Int = 0
    
    // MARK: - Computed Properties
    
    /// The effective shadow clip value (custom or auto).
    var effectiveShadow: Int { customShadow ?? autoShadow }
    
    /// The effective highlight clip value (custom or auto).
    var effectiveHighlight: Int { customHighlight ?? autoHighlight }
    
    /// The effective crop quad (active or full frame fallback).
    var effectiveQuad: Quad { activeQuad ?? .fullFrame }
    
    /// Returns the processed image with the current rotation applied.
    var displayImage: UIImage {
        guard rotationSteps % 4 != 0 else { return processedImage }
        
        let radians = CGFloat(rotationSteps) * (.pi / 2)
        let size = processedImage.size
        
        // Calculate the new bounding size after rotation
        let rotatedSize: CGSize
        if rotationSteps % 2 == 1 {
            rotatedSize = CGSize(width: size.height, height: size.width)
        } else {
            rotatedSize = size
        }
        
        let renderer = UIGraphicsImageRenderer(size: rotatedSize)
        return renderer.image { ctx in
            ctx.cgContext.translateBy(x: rotatedSize.width / 2, y: rotatedSize.height / 2)
            ctx.cgContext.rotate(by: radians)
            processedImage.draw(in: CGRect(
                x: -size.width / 2,
                y: -size.height / 2,
                width: size.width,
                height: size.height
            ))
        }
    }
    
    /// Rotates the image 90° clockwise.
    mutating func rotateCW() {
        rotationSteps = (rotationSteps + 1) % 4
    }
}
