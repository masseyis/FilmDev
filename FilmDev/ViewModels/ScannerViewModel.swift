import SwiftUI
import Photos
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Main view model that orchestrates the full processing pipeline:
/// image input → edge detection → crop → invert → auto-levels → preview → export.
@MainActor
@Observable
final class ScannerViewModel {
    
    // MARK: - State
    
    var processedImages: [ProcessedImage] = []
    var isProcessing = false
    var processingProgress: Double = 0
    var currentProcessingIndex: Int = 0
    var totalToProcess: Int = 0
    var showingResults = false
    var errorMessage: String?
    var showError = false
    var saveSuccessCount = 0
    var showSaveSuccess = false
    var processingStepDescription: String = ""
    
    // MARK: - Processing
    
    /// Processes one or more raw negative images through the full pipeline.
    func processImages(_ images: [PlatformImage]) {
        guard !images.isEmpty else { return }
        
        isProcessing = true
        processedImages = []
        processingProgress = 0
        currentProcessingIndex = 0
        totalToProcess = images.count
        processingStepDescription = ""
        
        // Run heavy processing on background thread to avoid blocking UI (and priority inversion)
        Task.detached(priority: .userInitiated) {
            for (index, image) in images.enumerated() {
                await MainActor.run {
                    self.currentProcessingIndex = index + 1
                    self.processingProgress = Double(index) / Double(images.count)
                    self.processingStepDescription = "Detecting edges…"
                }
                
                // Step 1: Normalize orientation (Heavy operation)
                let normalised = image.normalised()
                
                // Step 2: Detect quad
                let detectedQuad = await EdgeDetector.detect(normalised)
                
                // Step 3: Perspective-correct crop
                await MainActor.run {
                    self.processingStepDescription = "Cropping…"
                }
                
                let cropped: PlatformImage
                if let quad = detectedQuad {
                    cropped = EdgeDetector.crop(normalised, quad: quad)
                } else {
                    cropped = normalised
                }
                
                // Step 4: Compute levels
                await MainActor.run {
                    self.processingStepDescription = "Analysing levels…"
                }
                let levels = ImageProcessor.computeLevels(cropped)
                
                // Step 5: Process negative with auto levels
                await MainActor.run {
                    self.processingStepDescription = "Inverting negative…"
                }
                let processed = ImageProcessor.processNegative(cropped, shadow: levels.shadow, highlight: levels.highlight)
                
                let result = ProcessedImage(
                    originalImage: normalised,
                    detectedQuad: detectedQuad,
                    activeQuad: detectedQuad,
                    croppedImage: cropped,
                    autoShadow: levels.shadow,
                    autoHighlight: levels.highlight,
                    processedImage: processed
                )
                
                await MainActor.run {
                    self.processedImages.append(result)
                }
            }
            
            await MainActor.run {
                self.processingProgress = 1.0
                self.isProcessing = false
                self.showingResults = true
            }
        }
    }
    
    // MARK: - Re-processing
    
    /// Re-processes a single image with an adjusted quad and/or levels.
    func reprocess(at index: Int, quad: Quad?, shadow: Int?, highlight: Int?) {
        guard processedImages.indices.contains(index) else { return }
        
        let item = processedImages[index]
        let activeQuad = quad ?? item.activeQuad
        let effectiveShadow = shadow ?? item.effectiveShadow
        let effectiveHighlight = highlight ?? item.effectiveHighlight
        
        // Re-crop if quad changed
        let cropped: PlatformImage
        if let q = activeQuad {
            cropped = EdgeDetector.crop(item.originalImage, quad: q)
        } else {
            cropped = item.originalImage
        }
        
        // Re-compute levels if crop changed and no custom levels set
        let finalShadow: Int
        let finalHighlight: Int
        if quad != nil && shadow == nil && highlight == nil {
            // Quad changed, auto-detect new levels on new crop
            let levels = ImageProcessor.computeLevels(cropped)
            finalShadow = levels.shadow
            finalHighlight = levels.highlight
        } else {
            finalShadow = effectiveShadow
            finalHighlight = effectiveHighlight
        }
        
        // Re-process
        let processed = ImageProcessor.processNegative(cropped, shadow: finalShadow, highlight: finalHighlight)
        
        processedImages[index].activeQuad = activeQuad
        processedImages[index].croppedImage = cropped
        processedImages[index].customShadow = shadow
        processedImages[index].customHighlight = highlight
        processedImages[index].processedImage = processed
        processedImages[index].isSaved = false
        processedImages[index].rotationSteps = 0
    }
    
    // MARK: - Export
    
    /// Saves a single processed image.
    func saveToPhotos(_ processedImage: ProcessedImage) {
        #if os(iOS)
        saveToPhotosLibrary([processedImage])
        #else
        saveToDisk([processedImage])
        #endif
    }
    
    /// Saves all processed images.
    func saveAllToPhotos() {
        #if os(iOS)
        saveToPhotosLibrary(processedImages.filter { !$0.isSaved })
        #else
        saveToDisk(processedImages.filter { !$0.isSaved })
        #endif
    }
    
    #if os(iOS)
    private func saveToPhotosLibrary(_ images: [ProcessedImage]) {
        guard !images.isEmpty else { return }
        let imagesToSave = images.map { ($0.id, $0.displayImage) }
        let count = images.count
        
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "Photo library access denied. Please enable in Settings."
                    self?.showError = true
                }
                return
            }
            
            PHPhotoLibrary.shared().performChanges {
                for (_, image) in imagesToSave {
                    let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
                    request.creationDate = Date()
                }
            } completionHandler: { success, error in
                Task { @MainActor [weak self] in
                    if success {
                        for item in images {
                            if let idx = self?.processedImages.firstIndex(where: { $0.id == item.id }) {
                                self?.processedImages[idx].isSaved = true
                            }
                        }
                        self?.saveSuccessCount = count
                        self?.showSaveSuccess = true
                    } else {
                        self?.errorMessage = error?.localizedDescription ?? "Failed to save images."
                        self?.showError = true
                    }
                }
            }
        }
    }
    #else
    private func saveToDisk(_ images: [ProcessedImage]) {
        // Simple "Save to Downloads" for now, or we can use NSOpenPanel in the View
        // For macOS, typically the View handles the Save dialog.
        // Or we can save to Pictures/FilmDev folder.
        
        let fileManager = FileManager.default
        guard let picturesURL = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first else { return }
        let saveURL = picturesURL.appendingPathComponent("FilmDev Output")
        
        do {
            try fileManager.createDirectory(at: saveURL, withIntermediateDirectories: true)
            
            for item in images {
                let filename = "FilmDev_\(Int(Date().timeIntervalSince1970))_\(item.id.uuidString.prefix(4)).jpg"
                let fileURL = saveURL.appendingPathComponent(filename)
                
                if let tiffData = item.displayImage.tiffRepresentation,
                   let bitmap = NSBitmapImageRep(data: tiffData),
                   let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
                    try jpegData.write(to: fileURL)
                    
                    if let idx = processedImages.firstIndex(where: { $0.id == item.id }) {
                        processedImages[idx].isSaved = true
                    }
                }
            }
            
            saveSuccessCount = images.count
            showSaveSuccess = true
            
        } catch {
            errorMessage = "Failed to save to Pictures folder: \(error.localizedDescription)"
            showError = true
        }
    }
    #endif
    
    /// Resets state for a new scanning session.
    func reset() {
        processedImages = []
        isProcessing = false
        processingProgress = 0
        showingResults = false
        errorMessage = nil
        showError = false
    }
}
