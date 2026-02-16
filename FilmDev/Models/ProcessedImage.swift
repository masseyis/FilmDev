import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Represents a single film negative that has been processed into a positive image.
/// Stores intermediate results so the user can re-edit crop or levels.
struct ProcessedImage: Identifiable {
    let id = UUID()
    
    /// Original captured/imported image (orientation-normalized).
    let originalImage: PlatformImage
    
    /// Auto-detected crop quad from Vision (nil if no rectangle found).
    let detectedQuad: Quad?
    
    /// Currently active crop quad (starts as detectedQuad, user can adjust).
    var activeQuad: Quad?
    
    /// Image after perspective correction (cropped).
    var croppedImage: PlatformImage
    
    /// Auto-detected shadow clip point (0–255).
    let autoShadow: Int
    
    /// Auto-detected highlight clip point (0–255).
    let autoHighlight: Int
    
    /// User-adjusted shadow clip (nil = use auto).
    var customShadow: Int?
    
    /// User-adjusted highlight clip (nil = use auto).
    var customHighlight: Int?
    
    /// Final processed image.
    var processedImage: PlatformImage
    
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
    var displayImage: PlatformImage {
        guard rotationSteps % 4 != 0 else { return processedImage }
        let degrees = CGFloat(rotationSteps) * 90.0
        return processedImage.rotated(by: degrees)
    }
    
    /// Rotates the image 90° clockwise.
    mutating func rotateCW() {
        rotationSteps = (rotationSteps + 1) % 4
    }
}
