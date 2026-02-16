import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Landing screen with premium dark-theme aesthetic and two primary actions:
/// capture with camera or choose from photo library.
struct HomeView: View {
    @State private var viewModel = ScannerViewModel()
    @State private var showCamera = false
    @State private var showPicker = false
    @State private var showFileImporter = false
    @State private var capturedImage: PlatformImage?
    @State private var selectedImages: [PlatformImage] = []
    
    var body: some View {
        NavigationStack {
            ZStack {
                // Background gradient
                LinearGradient(
                    colors: [
                        Color(red: 0.06, green: 0.06, blue: 0.10),
                        Color(red: 0.10, green: 0.08, blue: 0.14),
                        Color(red: 0.06, green: 0.06, blue: 0.10)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                
                VStack(spacing: 0) {
                    Spacer()
                    
                    // App icon / hero
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.95, green: 0.75, blue: 0.55),
                                            Color(red: 0.85, green: 0.55, blue: 0.45)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 88, height: 88)
                                .shadow(color: Color(red: 0.95, green: 0.75, blue: 0.55).opacity(0.3), radius: 20)
                            
                            Image(systemName: "film")
                                .font(.system(size: 38, weight: .medium))
                                .foregroundStyle(.white)
                        }
                        
                        VStack(spacing: 6) {
                            Text("FilmDev")
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [.white, Color(red: 0.85, green: 0.85, blue: 0.90)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                            
                            Text("Convert B&W negatives to positives")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.5))
                        }
                    }
                    
                    Spacer()
                    
                    // Action buttons
                    VStack(spacing: 14) {
                        ActionButton(
                            title: "Capture with Camera",
                            subtitle: "Photograph a film negative",
                            icon: "camera.fill",
                            gradient: [
                                Color(red: 0.95, green: 0.75, blue: 0.55),
                                Color(red: 0.85, green: 0.55, blue: 0.45)
                            ]
                        ) {
                            showCamera = true
                        }
                        
                        ActionButton(
                            title: "Choose from Library",
                            subtitle: "Select existing negative scans",
                            icon: "photo.on.rectangle.angled",
                            gradient: [
                                Color(red: 0.55, green: 0.65, blue: 0.85),
                                Color(red: 0.45, green: 0.50, blue: 0.75)
                            ]
                        ) {
                            #if os(iOS)
                            showPicker = true
                            #else
                            showFileImporter = true
                            #endif
                        }
                    }
                    .padding(.horizontal, 24)
                    
                    Spacer()
                    
                    // Ko-fi support link
                    Button {
                        if let url = URL(string: "https://ko-fi.com/masseyis") {
                            #if os(iOS)
                            UIApplication.shared.open(url)
                            #else
                            NSWorkspace.shared.open(url)
                            #endif
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "cup.and.saucer.fill")
                                .font(.system(size: 13))
                            Text("Support this app")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.35))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 24)
                }
            }
            .navigationDestination(isPresented: $viewModel.showingResults) {
                ResultView(viewModel: viewModel)
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showCamera) {
                CameraView(capturedImage: $capturedImage)
            }
            .sheet(isPresented: $showPicker) {
                ImagePickerView(selectedImages: $selectedImages)
            }
            #else
            .sheet(isPresented: $showCamera) {
                CameraView(capturedImage: $capturedImage)
                    .frame(minWidth: 500, minHeight: 400) // Minimum size for camera window
            }
            #endif
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    let images = urls.compactMap { url -> PlatformImage? in
                        guard url.startAccessingSecurityScopedResource() else { return nil }
                        defer { url.stopAccessingSecurityScopedResource() }
                        #if os(macOS)
                        return NSImage(contentsOf: url)
                        #else
                        if let data = try? Data(contentsOf: url) {
                            return UIImage(data: data)
                        }
                        return nil
                        #endif
                    }
                    if !images.isEmpty {
                        viewModel.processImages(images)
                    }
                case .failure(let error):
                    print("File import failed: \(error.localizedDescription)")
                }
            }
            .overlay {
                if viewModel.isProcessing {
                    ProcessingOverlay(
                        progress: viewModel.processingProgress,
                        current: viewModel.currentProcessingIndex,
                        total: viewModel.totalToProcess,
                        stepDescription: viewModel.processingStepDescription
                    )
                }
            }
            .onChange(of: capturedImage) { _, newValue in
                if let image = newValue {
                    viewModel.processImages([image])
                    capturedImage = nil
                }
            }
            .onChange(of: selectedImages) { _, newValue in
                if !newValue.isEmpty {
                    viewModel.processImages(newValue)
                    selectedImages = []
                }
            }
        }
    }
}

// MARK: - Action Button

private struct ActionButton: View {
    let title: String
    let subtitle: String
    let icon: String
    let gradient: [Color]
    let action: () -> Void
    
    @State private var isPressed = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(
                            LinearGradient(
                                colors: gradient,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 52, height: 52)
                    
                    Image(systemName: icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                    
                    Text(subtitle)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.3))
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color.white.opacity(isPressed ? 0.08 : 0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(ScaleButtonStyle())
    }
}

// MARK: - Processing Overlay

private struct ProcessingOverlay: View {
    let progress: Double
    let current: Int
    let total: Int
    let stepDescription: String
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
                .ignoresSafeArea()
            
            VStack(spacing: 24) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.1), lineWidth: 4)
                        .frame(width: 80, height: 80)
                    
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.95, green: 0.75, blue: 0.55),
                                    Color(red: 0.85, green: 0.55, blue: 0.45)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round)
                        )
                        .frame(width: 80, height: 80)
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.3), value: progress)
                    
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.55))
                }
                
                VStack(spacing: 6) {
                    Text("Developing…")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                    
                    Text("Processing image \(current) of \(total)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.5))
                    
                    if !stepDescription.isEmpty {
                        Text(stepDescription)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.55).opacity(0.8))
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.2), value: stepDescription)
                    }
                }
            }
        }
    }
}

// MARK: - Button Style

private struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}

#Preview {
    HomeView()
        .preferredColorScheme(.dark)
}
