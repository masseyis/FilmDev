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
                
                // Step 1: Edge detection (runs off main actor)
                let cropped = await EdgeDetector.detectAndCrop(image)
                
                // Step 2: Process negative (CPU-bound, run off main)
                processingStepDescription = "Inverting negative…"
                let processed = await Task.detached(priority: .userInitiated) {
                    ImageProcessor.processNegative(cropped)
                }.value
                
                let result = ProcessedImage(
                    originalImage: image,
                    processedImage: processed
                )
                processedImages.append(result)
            }
            
            processingProgress = 1.0
            isProcessing = false
            showingResults = true
        }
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
        
        // Capture images before leaving main actor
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
