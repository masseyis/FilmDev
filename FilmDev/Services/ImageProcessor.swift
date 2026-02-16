import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreImage
import CoreImage.CIFilterBuiltins
import Accelerate

/// Image processing pipeline that converts a B&W film negative into a positive image
/// with auto-levels adjustment and deep blacks.
///
/// The pipeline is: invert → desaturate → auto-levels (linear remap in pixel domain).
/// Edge detection and perspective correction are handled by EdgeDetector.
final class ImageProcessor {
    
    private static let context = CIContext(options: [.useSoftwareRenderer: false])
    
    // MARK: - Tuning Parameters (matched to Python test harness)
    
    /// Shadow percentile for black point (5th percentile)
    private static let shadowPercentile: Double = 0.05
    /// Highlight percentile for white point (99.5th percentile)
    private static let highlightPercentile: Double = 0.995
    
    // MARK: - Processing Steps
    
    enum ProcessingStep: String {
        case inversion = "Inverting negative…"
        case autoLevels = "Adjusting levels…"
        case rendering = "Rendering…"
    }
    
    // MARK: - Level Computation
    
    /// Computes the auto-detected shadow and highlight clip points (0–255).
    /// Operates in the pixel domain on an already-inverted grayscale image.
    static func computeLevels(_ image: PlatformImage) -> (shadow: Int, highlight: Int) {
        guard let cgInput = image.cgImage else { return (0, 255) }
        
        let width = cgInput.width
        let height = cgInput.height
        let totalPixels = width * height
        
        let colorSpace = CGColorSpaceCreateDeviceGray()
        var pixels = [UInt8](repeating: 0, count: totalPixels)
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return (0, 255) }
        
        ctx.draw(cgInput, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        // Invert first (we're computing levels on the inverted image)
        for i in 0..<totalPixels {
            pixels[i] = 255 - pixels[i]
        }
        
        // Build histogram
        var histogram = [Int](repeating: 0, count: 256)
        for pixel in pixels {
            histogram[Int(pixel)] += 1
        }
        
        // Shadow (5th percentile)
        let shadowThreshold = Int(Double(totalPixels) * shadowPercentile)
        var cumulative = 0
        var shadowBin = 0
        for i in 0..<256 {
            cumulative += histogram[i]
            if cumulative >= shadowThreshold {
                shadowBin = i
                break
            }
        }
        
        // Highlight (99.5th percentile)
        let highlightThreshold = Int(Double(totalPixels) * highlightPercentile)
        cumulative = 0
        var highlightBin = 255
        for i in 0..<256 {
            cumulative += histogram[i]
            if cumulative >= highlightThreshold {
                highlightBin = i
                break
            }
        }
        
        return (shadow: shadowBin, highlight: highlightBin)
    }
    
    // MARK: - Public API
    
    /// Full processing pipeline with auto-detected levels.
    static func processNegative(_ image: PlatformImage, stepCallback: ((ProcessingStep) -> Void)? = nil) -> PlatformImage {
        let levels = computeLevels(image)
        return processNegative(image, shadow: levels.shadow, highlight: levels.highlight, stepCallback: stepCallback)
    }
    
    /// Processing pipeline with custom shadow/highlight clip points.
    static func processNegative(_ image: PlatformImage, shadow: Int, highlight: Int, stepCallback: ((ProcessingStep) -> Void)? = nil) -> PlatformImage {
        guard let cgInput = image.cgImage else { return image }
        
        stepCallback?(.inversion)
        
        let width = cgInput.width
        let height = cgInput.height
        let totalPixels = width * height
        
        let colorSpace = CGColorSpaceCreateDeviceGray()
        var pixels = [UInt8](repeating: 0, count: totalPixels)
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return image }
        
        ctx.draw(cgInput, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        // Invert (255 - pixel)
        for i in 0..<totalPixels {
            pixels[i] = 255 - pixels[i]
        }
        
        stepCallback?(.autoLevels)
        
        let shadowBin = shadow
        let highlightBin = highlight
        
        // Linear remap
        guard highlightBin > shadowBin else {
            stepCallback?(.rendering)
            guard let output = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.makeImage() else { return image }
            return PlatformImage(cgImage: output)
        }
        
        let shadowD = Double(shadowBin)
        let highlightD = Double(highlightBin)
        let range = highlightD - shadowD
        
        for i in 0..<totalPixels {
            let value = Double(pixels[i])
            let mapped = ((value - shadowD) / range).clamped(to: 0.0...1.0)
            pixels[i] = UInt8(mapped * 255.0)
        }
        
        stepCallback?(.rendering)
        
        guard let outputCtx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let outputCG = outputCtx.makeImage() else {
            return image
        }
        
        return PlatformImage(cgImage: outputCG)
    }
}

// MARK: - Helpers

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
