import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// Copies of files added from this phone, so they can be previewed. The server keeps only their text.
enum LocalDocs {
    static var folder: URL {
        let url = URL.applicationSupportDirectory.appending(path: "docs")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func url(_ id: String) -> URL? {
        ["pdf", "jpg"].map { folder.appending(path: "\(id).\($0)") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    static func save(_ data: Data, id: String, type: String) {
        try? data.write(to: folder.appending(path: "\(id).\(type)"), options: [.atomic, .completeFileProtection])
    }
    static func remove(_ id: String) {
        if let url = url(id) { try? FileManager.default.removeItem(at: url) }
    }
}

struct PDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

struct DocsView: View {
    @Environment(Store.self) private var store
    @State private var docs: [J] = []
    @State private var images: [UIImage] = []
    @AppStorage("addAsSkill") private var asSkill = false
    @State private var importing = false
    @State private var progress = ""

    var body: some View {
        Page {
            Text("Nova reads these and uses them when they're relevant. A skill also guides how replies are written.")
                .font(.footnote).foregroundStyle(.secondary)

            Button { importing = true } label: {
                Label("Add a PDF or text file", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            PhotoStrip(images: $images)
            if !images.isEmpty { Button("Add these photos") { Task { await uploadImages() } } }
            Toggle("Add new ones as a skill", isOn: $asSkill)
            if !progress.isEmpty { HStack { ProgressView(); Note(progress) } }

            Text("Your documents").font(.headline).padding(.top, 8)
            if docs.isEmpty { Note("No documents yet") }
            ForEach(docs) { doc in
                NavigationLink { DocDetailView(doc: doc) { Task { await load() } } } label: { row(doc) }
                    .buttonStyle(.plain)
                Divider()
            }
        }
        .disabled(!progress.isEmpty)
        .navigationTitle("Docs")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .plainText], allowsMultipleSelection: true) { result in
            if let urls = try? result.get() { Task { await uploadFiles(urls) } }
        }
        .task(id: store.stamps["docs"]) { await load() }
    }

    private func row(_ doc: J) -> some View {
        HStack(spacing: 14) {
            Image(systemName: doc["kind"].str == "image" ? "photo" : "doc.text").font(.title2).foregroundStyle(.tint).frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(doc["name"].str).lineLimit(2).multilineTextAlignment(.leading)
                Note((doc["role"].str == "skill" ? "Skill" : "Reference") + (doc["pages"].int > 0 ? " · \(doc["pages"].int) pages" : ""))
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }

    private func load() async {
        if let r = await store.run("/api/documents") { docs = r["documents"].arr }
    }

    private func send(_ fields: [String: String], file: (name: String, data: Data)? = nil, keep: (data: Data, type: String)? = nil) async {
        var all = fields
        if asSkill { all["role"] = "skill" }
        do {
            let r = try await store.upload(fields: all, file: file)
            if let keep { LocalDocs.save(keep.data, id: r["id"].str, type: keep.type) }
            store.say("Added \(r["name"].str)")
        } catch { store.problem = error.localizedDescription }
    }

    private func uploadFiles(_ urls: [URL]) async {
        for url in urls {
            let name = url.lastPathComponent
            progress = "Reading \(name)"
            guard let doc = try? readDocument(url) else { store.problem = "Couldn't read \(name)"; continue }
            let keep: (data: Data, type: String)? = url.pathExtension.lowercased() == "pdf" ? (doc.data, "pdf") : nil
            if !doc.text.isEmpty && doc.text.utf8.count < 4_000_000 {
                await send(["name": name, "text": doc.text, "pages": String(doc.pages)], keep: keep)
            } else if doc.data.count <= 4 * 1024 * 1024 {
                await send([:], file: (name, doc.data), keep: keep)
            } else {
                store.problem = "\(name) is too large or has no readable text."
            }
        }
        progress = ""
        await load()
    }

    private func uploadImages() async {
        for (i, image) in images.enumerated() {
            progress = "Reading photo \(i + 1) of \(images.count)"
            if let url = jpegDataURL(image, maxSide: 1600, quality: 0.85) {
                await send(["name": "Image", "image": url], keep: image.jpegData(compressionQuality: 0.85).map { ($0, "jpg") })
            }
        }
        images = []
        progress = ""
        await load()
    }
}

/// One document: preview, what's inside, and its settings.
struct DocDetailView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let doc: J
    let changed: () -> Void
    @State private var skill = false
    @State private var text = ""
    @State private var note = "Loading…"
    @State private var confirm = false

    var body: some View {
        Page {
            Text(doc["name"].str).font(.title2.bold())
            Note((doc["pages"].int > 0 ? "\(doc["pages"].int) pages · " : "") + "\(doc["chunk_count"].int) parts")
            Toggle("Use it as a skill", isOn: Binding(get: { skill }, set: { value in
                skill = value
                Task {
                    if await store.run("/api/documents/\(doc.id)", "PATCH", ["role": value ? "skill" : "reference"]) != nil { changed() }
                    else { skill = !value }
                }
            }))
            Divider()
            Text("Preview").font(.headline)
            if let url = LocalDocs.url(doc.id) {
                if url.pathExtension == "pdf" {
                    PDFPreview(url: url).frame(height: 420).clipShape(.rect(cornerRadius: 14))
                } else if let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 14))
                }
            } else {
                Note("A picture of the file is only available for files added from this phone.")
            }
            Divider()
            Text("What's inside").font(.headline)
            if text.isEmpty { Note(note) } else { Text(text).font(.callout).textSelection(.enabled) }
            Divider()
            Button("Delete document", role: .destructive) { confirm = true }
                .confirmationDialog("Delete this document?", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        Task {
                            if await store.run("/api/documents/\(doc.id)", "DELETE") != nil { LocalDocs.remove(doc.id); changed(); dismiss() }
                        }
                    }
                }
        }
        .navigationTitle("Document")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            skill = doc["role"].str == "skill"
            do {
                let r = try await store.api("/api/documents/\(doc.id)")
                text = r["text"].str
                if text.isEmpty { note = "No text found." }
            } catch {
                note = "Your server can't send the text yet. It needs a small update."
            }
        }
    }
}
