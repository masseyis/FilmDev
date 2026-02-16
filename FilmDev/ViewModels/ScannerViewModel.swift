import SwiftUI
import Photos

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
    func processImages(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        
        isProcessing = true
        processedImages = []
        processingProgress = 0
        currentProcessingIndex = 0
        totalToProcess = images.count
        processingStepDescription = ""
        
        Task {
            for (index, image) in images.enumerated() {
                currentProcessingIndex = index + 1
                processingProgress = Double(index) / Double(images.count)
                processingStepDescription = "Detecting edges…"
                
                // Step 1: Normalize orientation
                let normalised = image.normalised()
                
                // Step 2: Detect quad
                let detectedQuad = await EdgeDetector.detect(normalised)
                
                // Step 3: Perspective-correct crop
                processingStepDescription = "Cropping…"
                let cropped: UIImage
                if let quad = detectedQuad {
                    cropped = EdgeDetector.crop(normalised, quad: quad)
                } else {
                    cropped = normalised
                }
                
                // Step 4: Compute levels
                processingStepDescription = "Analysing levels…"
                let levels = await Task.detached(priority: .userInitiated) {
                    ImageProcessor.computeLevels(cropped)
                }.value
                
                // Step 5: Process negative with auto levels
                processingStepDescription = "Inverting negative…"
                let processed = await Task.detached(priority: .userInitiated) {
                    ImageProcessor.processNegative(cropped, shadow: levels.shadow, highlight: levels.highlight)
                }.value
                
                let result = ProcessedImage(
                    originalImage: normalised,
                    detectedQuad: detectedQuad,
                    activeQuad: detectedQuad,
                    croppedImage: cropped,
                    autoShadow: levels.shadow,
                    autoHighlight: levels.highlight,
                    processedImage: processed
                )
                processedImages.append(result)
            }
            
            processingProgress = 1.0
            isProcessing = false
            showingResults = true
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
        let cropped: UIImage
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
    
    /// Saves a single processed image to the camera roll.
    func saveToPhotos(_ processedImage: ProcessedImage) {
        let imageToSave = processedImage.displayImage
        let imageId = processedImage.id
        
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "Photo library access denied. Please enable in Settings."
                    self?.showError = true
                }
                return
            }
            
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest.creationRequestForAsset(from: imageToSave)
                request.creationDate = Date()
            } completionHandler: { success, error in
                Task { @MainActor [weak self] in
                    if success {
                        if let idx = self?.processedImages.firstIndex(where: { $0.id == imageId }) {
                            self?.processedImages[idx].isSaved = true
                        }
                        self?.saveSuccessCount = 1
                        self?.showSaveSuccess = true
                    } else {
                        self?.errorMessage = error?.localizedDescription ?? "Failed to save image."
                        self?.showError = true
                    }
                }
            }
        }
    }
    
    /// Saves all processed images to the camera roll.
    func saveAllToPhotos() {
        let unsaved = processedImages.filter { !$0.isSaved }
        guard !unsaved.isEmpty else { return }
        
        let imagesToSave = unsaved.map { ($0.id, $0.displayImage) }
        let unsavedCount = unsaved.count
        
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
                        for i in 0..<(self?.processedImages.count ?? 0) {
                            self?.processedImages[i].isSaved = true
                        }
                        self?.saveSuccessCount = unsavedCount
                        self?.showSaveSuccess = true
                    } else {
                        self?.errorMessage = error?.localizedDescription ?? "Failed to save images."
                        self?.showError = true
                    }
                }
            }
        }
    }
    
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
