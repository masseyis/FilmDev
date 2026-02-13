import SwiftUI

/// Displays processing progress with sub-step description.
struct ProcessingView: View {
    let progress: Double
    let currentIndex: Int
    let totalCount: Int
    let stepDescription: String
    
    var body: some View {
        VStack(spacing: 20) {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(Color(red: 0.95, green: 0.75, blue: 0.55))
            
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Processing image \(currentIndex) of \(totalCount)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    
                    if !stepDescription.isEmpty {
                        Text(stepDescription)
                            .font(.system(size: 12, weight: .regular, design: .monospaced))
                            .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.55).opacity(0.8))
                            .transition(.opacity)
                    }
                }
                
                Spacer()
                
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.95, green: 0.75, blue: 0.55))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: stepDescription)
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
        )
        .padding(.horizontal, 24)
    }
}
