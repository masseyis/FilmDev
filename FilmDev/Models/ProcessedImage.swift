import SwiftUI
import CoreImage

/// Represents a single film negative that has been processed into a positive image.
struct ProcessedImage: Identifiable {
    let id = UUID()
    let originalImage: UIImage
    let processedImage: UIImage
    let dateProcessed: Date = Date()
    
    /// Whether this image has been saved to the camera roll.
    var isSaved: Bool = false
    
    /// Current rotation in 90° increments (0, 1, 2, 3 = 0°, 90°, 180°, 270°).
    var rotationSteps: Int = 0
    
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
