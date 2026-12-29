import Photos
import SwiftUI

enum Theme {
    static let accent = Color(red: 0.05, green: 0.47, blue: 0.45)
    static let remove = Color(red: 0.82, green: 0.27, blue: 0.20)
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
}

func sizeText(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

/// 사진 축소본
struct AssetImage: View {
    let asset: PHAsset
    var side: CGFloat = 300
    var fill = true
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            if let image {
                if fill { Image(uiImage: image).resizable().scaledToFill() } else { Image(uiImage: image).resizable().scaledToFit() }
            }
        }
        .task(id: asset.localIdentifier) { load() }
    }

    private func load() {
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .opportunistic
        o.resizeMode = .fast
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: fill ? .aspectFill : .aspectFit, options: o) { result, _ in
            if let result { DispatchQueue.main.async { image = result } }
        }
    }
}

struct CheckMark: View {
    let on: Bool
    var color: Color = Theme.remove
    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, on ? color : Color.black.opacity(0.35))
            .accessibilityHidden(true)
    }
}

/// 화면 아래 고정 실행 단추
struct ActionBar: View {
    let title: String
    var detail = ""
    var color: Color = Theme.remove
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            Button(action: action) {
                Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(color)
            .disabled(!enabled)
        }
        .padding(.horizontal).padding(.vertical, 10)
        .background(.bar)
    }
}

struct WorkingOverlay: View {
    let text: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) { ProgressView(); Text(text).font(.subheadline).monospacedDigit() }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

extension View {
    func notice(_ message: Binding<String?>) -> some View {
        alert("안내", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("확인") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}

@MainActor
func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}
