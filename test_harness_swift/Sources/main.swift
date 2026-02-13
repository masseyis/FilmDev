#!/usr/bin/env swift
//
//  FilmDevDebug — macOS command-line test harness
//
//  Mirrors the iOS FilmDev pipeline exactly (Vision rectangle detection →
//  CIImage invert → desaturate → auto-levels) and saves intermediates at
//  every step for visual inspection.
//
//  Usage:
//      swift run FilmDevDebug <input_dir> <output_dir>
//
//  Output per image:
//      01_original.jpg
//      02_normalised.jpg       (EXIF orientation baked in)
//      03_rect_overlay.jpg     (detected rectangle drawn)
//      04_cropped.jpg          (perspective-corrected crop)
//      05_inverted.jpg         (tonal inversion)
//      06_desaturated.jpg      (grayscale)
//      07_final.jpg            (auto-levels applied)
//      diagnostics.txt         (parameters, rect coords, histogram stats)
//

import Foundation
import AppKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Configuration (mirrors iOS exactly)

let SHADOW_PERCENTILE: Double = 0.05
let HIGHLIGHT_PERCENTILE: Double = 0.995
let MIN_CONFIDENCE: Float = 0.5
let MIN_ASPECT_RATIO: Float = 0.3
let MAX_ASPECT_RATIO: Float = 1.0
let MIN_SIZE: Float = 0.1

let ciContext = CIContext(options: [.useSoftwareRenderer: false])

// MARK: - Image I/O Helpers

func loadImage(at url: URL) -> NSImage? {
    return NSImage(contentsOf: url)
}

func cgImage(from nsImage: NSImage) -> CGImage? {
    var rect = NSRect(origin: .zero, size: nsImage.size)
    return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}

func saveJPEG(_ cgImg: CGImage, to url: URL, quality: CGFloat = 0.92) {
    let bitmapRep = NSBitmapImageRep(cgImage: cgImg)
    guard let data = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
        print("  ⚠ Failed to encode JPEG: \(url.lastPathComponent)")
        return
    }
    try? data.write(to: url)
}

func saveCIImage(_ ciImage: CIImage, to url: URL) {
    guard let cg = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
        print("  ⚠ Failed to render CIImage: \(url.lastPathComponent)")
        return
    }
    saveJPEG(cg, to: url)
}

// MARK: - Drawing Overlay

func drawRectOverlay(on cgImg: CGImage, observation: VNRectangleObservation) -> CGImage? {
    let width = cgImg.width
    let height = cgImg.height
    
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    
    ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: width, height: height))
    
    // Vision coords: bottom-left origin, normalised 0…1
    let tl = CGPoint(x: observation.topLeft.x * CGFloat(width),
                     y: observation.topLeft.y * CGFloat(height))
    let tr = CGPoint(x: observation.topRight.x * CGFloat(width),
                     y: observation.topRight.y * CGFloat(height))
    let br = CGPoint(x: observation.bottomRight.x * CGFloat(width),
                     y: observation.bottomRight.y * CGFloat(height))
    let bl = CGPoint(x: observation.bottomLeft.x * CGFloat(width),
                     y: observation.bottomLeft.y * CGFloat(height))
    
    ctx.setStrokeColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
    ctx.setLineWidth(max(CGFloat(width) / 300, 3))
    ctx.beginPath()
    ctx.move(to: tl)
    ctx.addLine(to: tr)
    ctx.addLine(to: br)
    ctx.addLine(to: bl)
    ctx.closePath()
    ctx.strokePath()
    
    return ctx.makeImage()
}

// MARK: - Step 1: Rectangle Detection (mirrors EdgeDetector.swift)

func detectRectangle(in cgImg: CGImage) -> VNRectangleObservation? {
    let request = VNDetectRectanglesRequest()
    request.maximumObservations = 1
    request.minimumConfidence = MIN_CONFIDENCE
    request.minimumAspectRatio = MIN_ASPECT_RATIO
    request.maximumAspectRatio = MAX_ASPECT_RATIO
    request.minimumSize = MIN_SIZE
    
    let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
    try? handler.perform([request])
    
    return request.results?.first
}

// MARK: - Step 2: Perspective Correction (mirrors EdgeDetector.perspectiveCorrect)

func perspectiveCorrect(cgImg: CGImage, observation: VNRectangleObservation) -> CIImage? {
    let ciImage = CIImage(cgImage: cgImg)
    let imageSize = ciImage.extent.size
    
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
    
    return filter.outputImage
}

// MARK: - Step 3-5: Pixel-Domain Pipeline (invert + desaturate + auto-levels)
//
// All three operations are done in the pixel domain (raw byte manipulation)
// to avoid CIImage color space / extended-range float issues that caused
// histogram values to differ wildly from Python's cv2 byte operations.

/// Renders a CGImage to 8-bit grayscale pixels, inverts, computes auto-levels,
/// and returns a new CGImage. Also returns diagnostic info.
func pixelPipeline(cgImage: CGImage) -> (result: CGImage, shadowBin: Int, highlightBin: Int)? {
    let width = cgImage.width
    let height = cgImage.height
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
    ) else { return nil }
    
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    
    // Invert: 255 - pixel (matches Python cv2.bitwise_not + cv2.cvtColor grayscale)
    for i in 0..<totalPixels {
        pixels[i] = 255 - pixels[i]
    }
    
    // Build histogram
    var histogram = [Int](repeating: 0, count: 256)
    for pixel in pixels {
        histogram[Int(pixel)] += 1
    }
    
    // Shadow (5th percentile)
    let shadowThreshold = Int(Double(totalPixels) * SHADOW_PERCENTILE)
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
    let highlightThreshold = Int(Double(totalPixels) * HIGHLIGHT_PERCENTILE)
    cumulative = 0
    var highlightBin = 255
    for i in 0..<256 {
        cumulative += histogram[i]
        if cumulative >= highlightThreshold {
            highlightBin = i
            break
        }
    }
    
    // Linear remap: result = (pixel - shadow) / (highlight - shadow)
    guard highlightBin > shadowBin else { return nil }
    let shadow = Double(shadowBin)
    let highlight = Double(highlightBin)
    let range = highlight - shadow
    
    for i in 0..<totalPixels {
        let value = Double(pixels[i])
        let mapped = min(max((value - shadow) / range, 0.0), 1.0)
        pixels[i] = UInt8(mapped * 255.0)
    }
    
    // Create output CGImage
    guard let outCtx = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ), let outImage = outCtx.makeImage() else { return nil }
    
    return (outImage, shadowBin, highlightBin)
}

/// Saves an inverted (but not auto-leveled) intermediate for debugging.
func saveInvertedIntermediate(cgImage: CGImage, to url: URL) {
    let width = cgImage.width
    let height = cgImage.height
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
    ) else { return }
    
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    
    for i in 0..<totalPixels {
        pixels[i] = 255 - pixels[i]
    }
    
    guard let outCtx = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ), let outImage = outCtx.makeImage() else { return }
    
    saveJPEG(outImage, to: url)
}

// MARK: - Process Single Image

func processSingle(inputURL: URL, outputDir: URL) {
    let stem = inputURL.deletingPathExtension().lastPathComponent
    let imgDir = outputDir.appendingPathComponent(stem)
    try? FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
    
    var diag: [String] = []
    diag.append("Input: \(inputURL.path)")
    
    guard let nsImage = loadImage(at: inputURL),
          let cg = cgImage(from: nsImage) else {
        diag.append("ERROR: Failed to load image")
        let diagURL = imgDir.appendingPathComponent("diagnostics.txt")
        try? diag.joined(separator: "\n").write(to: diagURL, atomically: true, encoding: .utf8)
        return
    }
    
    let width = cg.width
    let height = cg.height
    diag.append("Size: \(width) × \(height)")
    
    // 01: Save original
    saveJPEG(cg, to: imgDir.appendingPathComponent("01_original.jpg"))
    
    // 02: Rectangle detection
    let observation = detectRectangle(in: cg)
    
    if let obs = observation {
        diag.append("Rectangle detected: confidence=\(obs.confidence)")
        diag.append("  topLeft:     (\(String(format: "%.4f", obs.topLeft.x)), \(String(format: "%.4f", obs.topLeft.y)))")
        diag.append("  topRight:    (\(String(format: "%.4f", obs.topRight.x)), \(String(format: "%.4f", obs.topRight.y)))")
        diag.append("  bottomLeft:  (\(String(format: "%.4f", obs.bottomLeft.x)), \(String(format: "%.4f", obs.bottomLeft.y)))")
        diag.append("  bottomRight: (\(String(format: "%.4f", obs.bottomRight.x)), \(String(format: "%.4f", obs.bottomRight.y)))")
        
        // Overlay
        if let overlay = drawRectOverlay(on: cg, observation: obs) {
            saveJPEG(overlay, to: imgDir.appendingPathComponent("02_rect_overlay.jpg"))
        }
        
        // 03: Perspective correction (the ONLY remaining CIFilter — for geometric transform)
        if let corrected = perspectiveCorrect(cgImg: cg, observation: obs),
           let croppedCG = ciContext.createCGImage(corrected, from: corrected.extent) {
            diag.append("Cropped size: \(croppedCG.width) × \(croppedCG.height)")
            saveJPEG(croppedCG, to: imgDir.appendingPathComponent("03_cropped.jpg"))
            
            // 04: Save inverted intermediate
            saveInvertedIntermediate(cgImage: croppedCG, to: imgDir.appendingPathComponent("04_inverted.jpg"))
            
            // 05-06: Full pixel pipeline (invert + auto-levels)
            if let result = pixelPipeline(cgImage: croppedCG) {
                diag.append("Shadow percentile (5th): \(result.shadowBin) / 255")
                diag.append("Highlight percentile (99.5th): \(result.highlightBin) / 255")
                diag.append("Tonal range: \(result.highlightBin - result.shadowBin)")
                saveJPEG(result.result, to: imgDir.appendingPathComponent("06_final.jpg"))
                diag.append("Status: OK")
            } else {
                diag.append("ERROR: Pixel pipeline failed (degenerate range?)")
            }
        } else {
            diag.append("ERROR: Perspective correction failed")
        }
    } else {
        diag.append("No rectangle detected — processing full image")
        saveJPEG(cg, to: imgDir.appendingPathComponent("02_rect_overlay.jpg"))
        saveJPEG(cg, to: imgDir.appendingPathComponent("03_cropped.jpg"))
        
        // 04: Save inverted intermediate
        saveInvertedIntermediate(cgImage: cg, to: imgDir.appendingPathComponent("04_inverted.jpg"))
        
        // 05-06: Full pixel pipeline
        if let result = pixelPipeline(cgImage: cg) {
            diag.append("Shadow percentile (5th): \(result.shadowBin) / 255")
            diag.append("Highlight percentile (99.5th): \(result.highlightBin) / 255")
            diag.append("Tonal range: \(result.highlightBin - result.shadowBin)")
            saveJPEG(result.result, to: imgDir.appendingPathComponent("06_final.jpg"))
            diag.append("Status: OK (no rectangle)")
        } else {
            diag.append("ERROR: Pixel pipeline failed (degenerate range?)")
        }
    }
    
    // Save diagnostics
    let diagURL = imgDir.appendingPathComponent("diagnostics.txt")
    try? diag.joined(separator: "\n").write(to: diagURL, atomically: true, encoding: .utf8)
}

// MARK: - Main

let supportedExtensions: Set<String> = ["jpg", "jpeg", "png", "tiff", "tif", "bmp", "heic"]

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("Usage: FilmDevDebug <input_dir> <output_dir>")
    exit(1)
}

let inputDir = URL(fileURLWithPath: args[1])
let outputDir = URL(fileURLWithPath: args[2])

guard FileManager.default.fileExists(atPath: inputDir.path) else {
    print("Error: Input directory does not exist: \(inputDir.path)")
    exit(1)
}

try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let contents = try FileManager.default.contentsOfDirectory(
    at: inputDir,
    includingPropertiesForKeys: nil
)

let imageFiles = contents.filter { url in
    supportedExtensions.contains(url.pathExtension.lowercased())
}.sorted { $0.lastPathComponent < $1.lastPathComponent }

print("FilmDevDebug — Swift Test Harness")
print("═══════════════════════════════════")
print("Input:  \(inputDir.path)")
print("Output: \(outputDir.path)")
print("Images: \(imageFiles.count)")
print("")

for (i, url) in imageFiles.enumerated() {
    print("[\(i + 1)/\(imageFiles.count)] \(url.lastPathComponent)")
    let start = CFAbsoluteTimeGetCurrent()
    processSingle(inputURL: url, outputDir: outputDir)
    let elapsed = CFAbsoluteTimeGetCurrent() - start
    print("  ✓ done in \(String(format: "%.2f", elapsed))s")
}

print("")
print("Done! Results in: \(outputDir.path)")
