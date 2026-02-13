import UIKit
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
    
    // MARK: - Public API
    
    /// Full processing pipeline with optional progress callback.
    static func processNegative(_ image: UIImage, stepCallback: ((ProcessingStep) -> Void)? = nil) -> UIImage {
        guard let cgInput = image.cgImage else { return image }
        
        stepCallback?(.inversion)
        
        // Do ALL processing in the pixel domain to avoid CIImage color space issues.
        // Step 1: Render to 8-bit grayscale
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
        
        // Step 2: Invert (255 - pixel), exactly like Python's cv2.bitwise_not
        for i in 0..<totalPixels {
            pixels[i] = 255 - pixels[i]
        }
        
        stepCallback?(.autoLevels)
        
        // Step 3: Compute histogram and percentiles
        var histogram = [Int](repeating: 0, count: 256)
        for pixel in pixels {
            histogram[Int(pixel)] += 1
        }
        
        // Find shadow (5th percentile)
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
        
        // Find highlight (99.5th percentile)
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
        
        // Step 4: Linear remap — exactly like Python:
        //   result = (pixel - shadow) / (highlight - shadow)
        //   result = clip(result, 0, 1) * 255
        guard highlightBin > shadowBin else {
            // Degenerate range — return inverted image as-is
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
            return UIImage(cgImage: output)
        }
        
        let shadow = Double(shadowBin)
        let highlight = Double(highlightBin)
        let range = highlight - shadow
        
        for i in 0..<totalPixels {
            let value = Double(pixels[i])
            let mapped = ((value - shadow) / range).clamped(to: 0.0...1.0)
            pixels[i] = UInt8(mapped * 255.0)
        }
        
        stepCallback?(.rendering)
        
        // Step 5: Create output CGImage from the processed pixel buffer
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
        
        return UIImage(cgImage: outputCG)
    }
}

// MARK: - Helpers

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
