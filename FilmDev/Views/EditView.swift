import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Two-step editor for adjusting crop and levels on a single processed image.
/// Step 1: Interactive quad crop adjustment.
/// Step 2: Shadow/highlight levels sliders with live preview.
struct EditView: View {
    @Bindable var viewModel: ScannerViewModel
    let imageIndex: Int
    @Environment(\.dismiss) private var dismiss
    
    @State private var currentStep = 0 // 0 = crop, 1 = levels
    @State private var editQuad: Quad = .fullFrame
    @State private var editShadow: Double = 0
    @State private var editHighlight: Double = 255
    @State private var previewImage: PlatformImage?
    @State private var isProcessing = false
    
    /// The cropped image for the current quad — cached to avoid re-cropping on every slider move.
    @State private var cachedCrop: PlatformImage?
    
    /// Task handle for cancelling in-flight preview renders.
    @State private var previewTask: Task<Void, Never>?
    
    /// Debounce task for slider changes.
    @State private var debounceTask: Task<Void, Never>?
    
    private var item: ProcessedImage? {
        viewModel.processedImages[safe: imageIndex]
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.06, green: 0.06, blue: 0.10)
                    .ignoresSafeArea()
                
                if let item {
                    VStack(spacing: 0) {
                        // Step indicator
                        stepIndicator
                            .padding(.top, 8)
                        
                        // Content
                        if currentStep == 0 {
                            cropStep(item: item)
                        } else {
                            levelsStep(item: item)
                        }
                        
                        // Action bar
                        actionBar
                    }
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(currentStep == 0 ? "Adjust Crop" : "Adjust Levels")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .cancellationAction) { // iOS: topBarLeading; macOS: cancellationAction
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            #if os(iOS)
            .toolbarBackground(Color(red: 0.06, green: 0.06, blue: 0.10), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
        }
        .onAppear {
            guard let item else { return }
            editQuad = item.activeQuad ?? item.detectedQuad ?? .fullFrame
            editShadow = Double(item.effectiveShadow)
            editHighlight = Double(item.effectiveHighlight)
        }
        .onDisappear {
            previewTask?.cancel()
            debounceTask?.cancel()
        }
    }
    
    // MARK: - Step Indicator
    
    private var stepIndicator: some View {
        HStack(spacing: 12) {
            stepBadge(title: "1. Crop", isActive: currentStep == 0, isComplete: currentStep > 0)
            
            Rectangle()
                .fill(currentStep > 0 ? Color.yellow : Color.white.opacity(0.2))
                .frame(width: 30, height: 2)
            
            stepBadge(title: "2. Levels", isActive: currentStep == 1, isComplete: false)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }
    
    private func stepBadge(title: String, isActive: Bool, isComplete: Bool) -> some View {
        Text(title)
            .font(.system(size: 13, weight: isActive ? .bold : .medium))
            .foregroundStyle(isActive ? Color.yellow : (isComplete ? Color.green : Color.white.opacity(0.4)))
    }
    
    // MARK: - Step 1: Crop
    
    private func cropStep(item: ProcessedImage) -> some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                let imageAspect = item.originalImage.size.width / item.originalImage.size.height
                let availableSize = geo.size
                let fitSize = aspectFitSize(imageAspect: imageAspect, in: availableSize)
                let offset = CGPoint(
                    x: (availableSize.width - fitSize.width) / 2,
                    y: (availableSize.height - fitSize.height) / 2
                )
                
                ZStack {
                    Image(platformImage: item.originalImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: fitSize.width, height: fitSize.height)
                        .position(x: availableSize.width / 2, y: availableSize.height / 2)
                    
                    QuadOverlayView(quad: $editQuad, image: item.originalImage, imageSize: item.originalImage.size)
                        .frame(width: fitSize.width, height: fitSize.height)
                        .offset(x: offset.x - (availableSize.width - fitSize.width) / 2,
                                y: offset.y - (availableSize.height - fitSize.height) / 2)
                        .position(x: availableSize.width / 2, y: availableSize.height / 2)
                }
            }
            
            // Reset button
            Button {
                if let detected = item.detectedQuad {
                    editQuad = detected
                } else {
                    editQuad = .fullFrame
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Reset to Auto")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.yellow.opacity(0.8))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)
        }
    }
    
    // MARK: - Step 2: Levels
    
    private func levelsStep(item: ProcessedImage) -> some View {
        VStack(spacing: 16) {
            // Preview image
            if let preview = previewImage {
                Image(platformImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.3), radius: 10)
                    .padding(.horizontal, 20)
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            
            // Sliders
            VStack(spacing: 14) {
                // Shadow slider
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Black Point")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Spacer()
                        Text("\(Int(editShadow))")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                    Slider(value: $editShadow, in: 0...254, step: 1)
                        .tint(Color(white: 0.3))
                        .onChange(of: editShadow) { _, _ in debouncedLevelsPreview() }
                }
                
                // Highlight slider
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("White Point")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Spacer()
                        Text("\(Int(editHighlight))")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                    Slider(value: $editHighlight, in: 1...255, step: 1)
                        .tint(Color(white: 0.8))
                        .onChange(of: editHighlight) { _, _ in debouncedLevelsPreview() }
                }
                
                // Reset
                Button {
                    editShadow = Double(item.autoShadow)
                    editHighlight = Double(item.autoHighlight)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Reset to Auto")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.yellow.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 4)
        }
    }
    
    // MARK: - Action Bar
    
    private var actionBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.white.opacity(0.1))
            
            HStack(spacing: 16) {
                if currentStep > 0 {
                    Button {
                        currentStep = 0
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                            Text("Back")
                        }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(Color.white.opacity(0.08))
                        )
                    }
                    .buttonStyle(.plain)
                }
                
                Button {
                    if currentStep == 0 {
                        // Move to levels step
                        currentStep = 1
                        generateCropPreview()
                    } else {
                        // Apply all changes
                        applyChanges()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isProcessing {
                            ProgressView().tint(.white)
                        }
                        Text(currentStep == 0 ? "Next: Levels" : "Apply")
                        if currentStep == 0 {
                            Image(systemName: "chevron.right")
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.95, green: 0.75, blue: 0.55),
                                        Color(red: 0.85, green: 0.55, blue: 0.45)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(isProcessing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }
    
    // MARK: - Processing
    
    private func generateCropPreview() {
        guard let item else { return }
        isProcessing = true
        let quad = editQuad
        
        previewTask?.cancel()
        previewTask = Task.detached(priority: .userInitiated) {
            let cropped = EdgeDetector.crop(item.originalImage, quad: quad)
            
            guard !Task.isCancelled else { return }
            
            let levels = ImageProcessor.computeLevels(cropped)
            let processed = ImageProcessor.processNegative(cropped, shadow: levels.shadow, highlight: levels.highlight)
            
            guard !Task.isCancelled else { return }
            
            await MainActor.run {
                cachedCrop = cropped
                editShadow = Double(levels.shadow)
                editHighlight = Double(levels.highlight)
                previewImage = processed
                isProcessing = false
            }
        }
    }
    
    /// Debounce slider changes — waits 150ms after the last change before rendering.
    private func debouncedLevelsPreview() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000) // 150ms
            guard !Task.isCancelled else { return }
            updateLevelsPreview()
        }
    }
    
    private func updateLevelsPreview() {
        guard let crop = cachedCrop else { return }
        let shadow = Int(editShadow)
        let highlight = Int(editHighlight)
        
        previewTask?.cancel()
        previewTask = Task.detached(priority: .userInitiated) {
            // Uses the cached crop — no need to re-crop on every slider move
            let processed = ImageProcessor.processNegative(crop, shadow: shadow, highlight: highlight)
            
            guard !Task.isCancelled else { return }
            
            await MainActor.run {
                previewImage = processed
            }
        }
    }
    
    private func applyChanges() {
        isProcessing = true
        let shadow = Int(editShadow)
        let highlight = Int(editHighlight)
        let quad = editQuad
        
        Task {
            viewModel.reprocess(
                at: imageIndex,
                quad: quad,
                shadow: shadow,
                highlight: highlight
            )
            isProcessing = false
            dismiss()
        }
    }
    
    // MARK: - Helpers
    
    private func aspectFitSize(imageAspect: CGFloat, in available: CGSize) -> CGSize {
        let containerAspect = available.width / available.height
        if imageAspect > containerAspect {
            let width = available.width
            return CGSize(width: width, height: width / imageAspect)
        } else {
            let height = available.height
            return CGSize(width: height * imageAspect, height: height)
        }
    }
}
