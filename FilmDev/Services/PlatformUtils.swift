#if os(macOS)
import AppKit
import SwiftUI

public typealias PlatformImage = NSImage
public typealias PlatformView = NSView
public typealias PlatformColor = NSColor
public typealias PlatformRect = NSRect
public typealias PlatformSize = NSSize
public typealias PlatformPoint = NSPoint

extension Image {
    init(platformImage: PlatformImage) {
        self.init(nsImage: platformImage)
    }
}

extension PlatformImage {
    var cgImage: CGImage? {
        var rect = CGRect(origin: .zero, size: self.size)
        return self.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
    
    // Force redraw to bake orientation/scaling into pixel data (critical for Vision)
    func normalised() -> PlatformImage {
        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return self }
        
        bitmapRep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmapRep)
        self.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        
        let newImage = NSImage(size: size)
        newImage.addRepresentation(bitmapRep)
        return newImage
    }
    
    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
    
    func rotated(by degrees: CGFloat) -> PlatformImage {
        guard degrees != 0 else { return self }
        
        var imageBounds = NSRect(origin: .zero, size: self.size)
        let boundsPath = NSBezierPath(rect: imageBounds)
        var transform = AffineTransform.identity
        transform.rotate(byDegrees: -degrees) // NSBezierPath rotates counter-clockwise
        boundsPath.transform(using: transform)
        let rotatedBounds = boundsPath.bounds
        
        let rotatedSize = rotatedBounds.size
        let rotatedImage = NSImage(size: rotatedSize)
        
        rotatedImage.lockFocus()
        
        // Center the coordinate system
        let context = NSGraphicsContext.current?.cgContext
        context?.translateBy(x: rotatedSize.width / 2, y: rotatedSize.height / 2)
        context?.rotate(by: -degrees * .pi / 180) // CGContext rotates counter-clockwise (radians)
        
        // Draw the image centered
        self.draw(in: NSRect(
            x: -self.size.width / 2,
            y: -self.size.height / 2,
            width: self.size.width,
            height: self.size.height
        ))
        
        rotatedImage.unlockFocus()
        return rotatedImage
    }
}

#else
import UIKit
import SwiftUI

public typealias PlatformImage = UIImage
public typealias PlatformView = UIView
public typealias PlatformColor = UIColor
public typealias PlatformRect = CGRect
public typealias PlatformSize = CGSize
public typealias PlatformPoint = CGPoint

extension Image {
    init(platformImage: PlatformImage) {
        self.init(uiImage: platformImage)
    }
}

extension PlatformImage {
    func rotated(by degrees: CGFloat) -> PlatformImage {
        guard degrees != 0 else { return self }
        
        let radians = degrees * (.pi / 180)
        let rotatedSize: CGSize
        
        // Calculate the new bounding size after rotation
        if Int(abs(degrees)) % 180 == 90 {
            rotatedSize = CGSize(width: size.height, height: size.width)
        } else {
            rotatedSize = size
        }
        
        let renderer = UIGraphicsImageRenderer(size: rotatedSize)
        return renderer.image { ctx in
            ctx.cgContext.translateBy(x: rotatedSize.width / 2, y: rotatedSize.height / 2)
            ctx.cgContext.rotate(by: radians)
            self.draw(in: CGRect(
                x: -size.width / 2,
                y: -size.height / 2,
                width: size.width,
                height: size.height
            ))
        }
    }
    
    /// Returns a copy of the image with EXIF orientation baked into the pixel data.
    func normalised() -> PlatformImage {
        guard imageOrientation != .up else { return self }
        
        UIGraphicsBeginImageContextWithOptions(size, false, scale)
        draw(in: CGRect(origin: .zero, size: size))
        let normalised = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        return normalised ?? self
    }
}
#endif
