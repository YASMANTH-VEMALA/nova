import SwiftUI
import PhotosUI

/// The message bar: one plus button, the text box with its send button inside.
struct Composer: View {
    let prompt: String
    @Binding var text: String
    @Binding var images: [UIImage]
    var limit = 3
    var busy = false
    var attachFile: (() -> Void)? = nil
    var hasFiles = false
    let send: () -> Void

    @State private var showPhotos = false
    @State private var picks: [PhotosPickerItem] = []

    private var canSend: Bool {
        !busy && (hasFiles || !images.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                HStack {
                    ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                            .clipShape(.rect(cornerRadius: 12))
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.7)).padding(3)
                            }
                            .onTapGesture { if images.indices.contains(index) { images.remove(at: index) } }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button("Photos", systemImage: "photo") { showPhotos = true }.disabled(images.count >= limit)
                    if let attachFile { Button("PDF or text file", systemImage: "doc") { attachFile() } }
                } label: {
                    Image(systemName: "plus").font(.title3).frame(width: 44, height: 44).contentShape(.circle)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Add")

                HStack(alignment: .bottom, spacing: 4) {
                    TextField(prompt, text: $text, axis: .vertical)
                        .lineLimit(1...5)
                        .padding(.leading, 16).padding(.vertical, 11)
                    Button {
                        // Finish any autocorrect or dictation first, or it can put the old text back after sending.
                        closeKeyboard()
                        Task { @MainActor in send() }
                    } label: {
                        Image(systemName: "arrow.up").font(.body.bold()).foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(canSend ? AnyShapeStyle(.tint) : AnyShapeStyle(.gray.opacity(0.4)), in: .circle)
                    }
                    .disabled(!canSend)
                    .padding(5)
                    .accessibilityLabel("Send")
                }
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .photosPicker(isPresented: $showPhotos, selection: $picks, maxSelectionCount: max(1, limit - images.count), matching: .images)
        .onChange(of: picks) {
            let chosen = picks
            if chosen.isEmpty { return }
            picks = []
            Task {
                for item in chosen {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data), images.count < limit {
                        images.append(image)
                    }
                }
            }
        }
    }
}
