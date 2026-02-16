import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Results gallery showing processed positive images with before/after comparison
/// and export controls.
struct ResultView: View {
    @Bindable var viewModel: ScannerViewModel
    @State private var selectedIndex = 0
    @State private var showOriginal = false
    @State private var showEdit = false
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        ZStack {
            // Background
            Color(red: 0.06, green: 0.06, blue: 0.10)
                .ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Image viewer
                if !viewModel.processedImages.isEmpty {
                    
                    #if os(iOS)
                    // iOS: Page TabView
                    TabView(selection: $selectedIndex) {
                        ForEach(Array(viewModel.processedImages.enumerated()), id: \.element.id) { index, item in
                            imageCard(item: item)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: viewModel.processedImages.count > 1 ? .automatic : .never))
                    .frame(maxHeight: .infinity)
                    #else
                    // macOS: Simple Carousel
                    ZStack {
                        if let item = viewModel.processedImages[safe: selectedIndex] {
                            imageCard(item: item)
                                .transition(.opacity)
                                .id(item.id) // Force redraw/transition on change
                        }
                        
                        // Navigation Arrows
                        if viewModel.processedImages.count > 1 {
                            HStack {
                                Button {
                                    withAnimation {
                                        selectedIndex = max(0, selectedIndex - 1)
                                    }
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.5))
                                        .padding(20)
                                        .background(Circle().fill(.black.opacity(0.3)))
                                }
                                .buttonStyle(.plain)
                                .disabled(selectedIndex == 0)
                                .opacity(selectedIndex == 0 ? 0 : 1)
                                
                                Spacer()
                                
                                Button {
                                    withAnimation {
                                        selectedIndex = min(viewModel.processedImages.count - 1, selectedIndex + 1)
                                    }
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.5))
                                        .padding(20)
                                        .background(Circle().fill(.black.opacity(0.3)))
                                }
                                .buttonStyle(.plain)
                                .disabled(selectedIndex == viewModel.processedImages.count - 1)
                                .opacity(selectedIndex == viewModel.processedImages.count - 1 ? 0 : 1)
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    #endif
                    
                    // Compare toggle — placed OUTSIDE the viewer
                    compareToggle
                        .padding(.bottom, 8)
                    
                    // Controls
                    controlBar
                }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text("Results")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                    
                    if viewModel.processedImages.count > 1 {
                        Text("\(selectedIndex + 1) of \(viewModel.processedImages.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
            }
            
            ToolbarItem(placement: .primaryAction) {
                Button("Done") {
                    viewModel.reset()
                    dismiss()
                }
                .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.55))
                .fontWeight(.semibold)
                .buttonStyle(.plain)
            }
        }
        #if os(iOS)
        .toolbarBackground(Color(red: 0.06, green: 0.06, blue: 0.10), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        #endif
        .alert("Error", isPresented: $viewModel.showError) {
            Button("OK") {}
        } message: {
            Text(viewModel.errorMessage ?? "An unknown error occurred.")
        }
        .sheet(isPresented: $showEdit) {
            EditView(viewModel: viewModel, imageIndex: selectedIndex)
            #if os(macOS)
                .frame(minWidth: 1000, minHeight: 800)
            #endif
        }
        .alert("Saved", isPresented: $viewModel.showSaveSuccess) {
            Button("OK") {}
        } message: {
            #if os(iOS)
            Text(viewModel.saveSuccessCount == 1
                 ? "Image saved to your camera roll."
                 : "\(viewModel.saveSuccessCount) images saved to your camera roll.")
            #else
            Text(viewModel.saveSuccessCount == 1
                 ? "Image saved to Pictures folder."
                 : "\(viewModel.saveSuccessCount) images saved to Pictures folder.")
            #endif
        }
    }
    
    // MARK: - Image Card
    
    private func imageCard(item: ProcessedImage) -> some View {
        ZStack {
            // Processed image (or original when toggled)
            Image(platformImage: showOriginal ? item.originalImage : item.displayImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
            
            // Before/After badge
            VStack {
                HStack {
                    Spacer()
                    Text(showOriginal ? "NEGATIVE" : "POSITIVE")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(showOriginal
                                      ? Color.red.opacity(0.7)
                                      : Color.green.opacity(0.7))
                        )
                        .padding(12)
                }
                Spacer()
            }
            
            // Saved indicator
            if item.isSaved {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.green)
                            .padding(12)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }
    
    // MARK: - Compare Toggle
    
    private var compareToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                showOriginal.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                Text(showOriginal ? "Show Positive" : "Show Original Negative")
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(Color.white.opacity(0.7))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Control Bar
    
    private var controlBar: some View {
        VStack(spacing: 12) {
            Divider()
                .overlay(Color.white.opacity(0.1))
            
            HStack(spacing: 12) {
                // Rotate
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if viewModel.processedImages.indices.contains(selectedIndex) {
                            viewModel.processedImages[selectedIndex].rotateCW()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rotate.right")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Rotate")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                
                // Edit
                Button {
                    showEdit = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Edit")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(Color.yellow.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.yellow.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.yellow.opacity(0.15), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            
            HStack(spacing: 16) {
                // Save current
                let currentItem = viewModel.processedImages[safe: selectedIndex]
                
                Button {
                    if let item = currentItem {
                        viewModel.saveToPhotos(item)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: currentItem?.isSaved == true ? "checkmark.circle.fill" : "square.and.arrow.down")
                            .font(.system(size: 16, weight: .semibold))
                        Text(currentItem?.isSaved == true ? "Saved" : "Save")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(currentItem?.isSaved == true ? .green : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(currentItem?.isSaved == true
                                  ? Color.green.opacity(0.15)
                                  : Color.white.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .disabled(currentItem?.isSaved == true)
                
                // Save all (only show for multi-image)
                if viewModel.processedImages.count > 1 {
                    let allSaved = viewModel.processedImages.allSatisfy { $0.isSaved }
                    
                    Button {
                        viewModel.saveAllToPhotos()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: allSaved ? "checkmark.circle.fill" : "square.and.arrow.down.on.square")
                                .font(.system(size: 16, weight: .semibold))
                            Text(allSaved ? "All Saved" : "Save All")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(
                                    LinearGradient(
                                        colors: allSaved
                                            ? [Color.green.opacity(0.15), Color.green.opacity(0.15)]
                                            : [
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
                    .disabled(allSaved)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }
}

// MARK: - Safe Collection Subscript

extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
