import SwiftUI
import UniformTypeIdentifiers

struct ChatMessage: Identifiable {
    let id = UUID()
    let role: String
    var content: String
    var images: [UIImage] = []
    var files: [String] = []
}

struct ChatFile: Identifiable {
    let id = UUID()
    let name: String
    let text: String
    let docID: Int?
    let note: String
}

struct ChatView: View {
    @Environment(Store.self) private var store
    @AppStorage("chat_id") private var chatID = 0
    @State private var title = ""
    @State private var messages: [ChatMessage] = []
    @State private var draft = ""
    @State private var images: [UIImage] = []
    @State private var files: [ChatFile] = []
    @State private var loading = false
    @State private var importing = false
    @State private var showList = false
    @State private var showMemory = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if messages.isEmpty { Note("Ask anything. Attach photos, screenshots or PDFs. Chats are saved.") }
                    ForEach(messages) { bubble($0) }
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .background { GlowBackground() }
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle(chatID == 0 ? "New chat" : (title.isEmpty ? "Chat" : title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("History", systemImage: "clock") { showList = true }
                Button("My memory", systemImage: "brain") { showMemory = true }
                Button("New chat", systemImage: "square.and.pencil") { Task { await open(0) } }.disabled(loading)
            }
            .sheet(isPresented: $showList) { ChatList(current: chatID) { id in showList = false; Task { await open(id) } } }
            .sheet(isPresented: $showMemory) { MemoryView() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .plainText], allowsMultipleSelection: true) { result in
                if let urls = try? result.get() { Task { await attach(urls) } }
            }
        }
        .task { if chatID != 0 && messages.isEmpty { await open(chatID) } }
    }

    private func bubble(_ m: ChatMessage) -> some View {
        let mine = m.role == "user"
        return VStack(alignment: .leading, spacing: 6) {
            if !m.images.isEmpty {
                HStack { ForEach(Array(m.images.enumerated()), id: \.offset) { Image(uiImage: $0.element).resizable().scaledToFit().frame(maxHeight: 90).clipShape(.rect(cornerRadius: 8)) } }
            }
            ForEach(m.files, id: \.self) { Label($0, systemImage: "doc").font(.footnote) }
            if m.content.isEmpty && !mine && loading { ProgressView() } else { Text(m.content).textSelection(.enabled) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassEffect(mine ? .regular.tint(.accentColor.opacity(0.35)) : .regular, in: .rect(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(files) { file in
                Button("\(file.name) · \(file.note)", systemImage: "xmark.circle") { files.removeAll { $0.id == file.id } }.font(.footnote)
            }
            HStack {
                PhotoStrip(images: $images, limit: 4)
                Button("Attach file", systemImage: "paperclip") { importing = true }.labelStyle(.iconOnly).buttonStyle(.glass)
            }
            HStack {
                TextField("Message", text: $draft, axis: .vertical).lineLimit(1...5).padding(12).glassEffect(.regular, in: .rect(cornerRadius: 22))
                Button("Send", systemImage: "arrow.up") { Task { await send() } }
                    .labelStyle(.iconOnly).buttonStyle(.glassProminent).disabled(loading)
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
    }

    private func open(_ id: Int) async {
        if id == 0 { chatID = 0; title = ""; messages = []; return }
        do {
            let r = try await store.api("/api/chats/\(id)")
            chatID = r["id"].int
            title = r["title"].str
            messages = r["messages"].arr.map { m in
                ChatMessage(role: m["role"].str, content: m["content"].str,
                            images: m["images"].arr.compactMap { imageFrom(dataURL: $0.str) },
                            files: m["files"].arr.map { $0["name"].str })
            }
        } catch {
            chatID = 0; title = ""; messages = []
            if (error as? APIError)?.status != 404 { store.problem = error.localizedDescription }
        }
    }

    private func attach(_ urls: [URL]) async {
        for url in urls.prefix(5) {
            let name = url.lastPathComponent
            guard let doc = try? readDocument(url), !doc.text.isEmpty else {
                store.problem = "No text found in \(name). For scanned PDFs, send screenshots."
                continue
            }
            var docID: Int?
            var note = "saved to Docs"
            do {
                docID = try await store.upload(fields: ["name": name, "text": doc.text, "pages": String(doc.pages)])["id"].int
            } catch {
                note = (error as? APIError)?.code == "duplicate" ? "already in Docs" : "not saved to Docs"
            }
            files.append(ChatFile(name: name, text: doc.text, docID: docID, note: note))
        }
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if loading || (text.isEmpty && images.isEmpty && files.isEmpty) { return }
        let sentImages = images, sentFiles = files
        let before = messages
        var body: [String: Any] = [
            "content": text,
            "images": sentImages.compactMap { jpegDataURL($0, maxSide: 1200, quality: 0.75) },
            "thumbs": sentImages.compactMap { jpegDataURL($0, maxSide: 480, quality: 0.6) },
            "files": sentFiles.map { f -> [String: Any] in
                var d: [String: Any] = ["name": f.name, "text": String(f.text.prefix(60000))]
                if let id = f.docID { d["doc_id"] = id }
                return d
            }
        ]
        if chatID != 0 { body["chat_id"] = chatID }
        messages.append(ChatMessage(role: "user", content: text, images: sentImages, files: sentFiles.map(\.name)))
        messages.append(ChatMessage(role: "assistant", content: ""))
        let index = messages.count - 1
        let answerID = messages[index].id
        draft = ""; images = []; files = []; loading = true
        func show(_ answer: String) {
            if messages.indices.contains(index) && messages[index].id == answerID { messages[index].content = answer }
        }
        do {
            let request = try store.request("/api/chat", method: "POST", body: body)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            let http = response as? HTTPURLResponse
            if (http?.statusCode ?? 0) >= 300 {
                var data = Data()
                for try await byte in bytes { data.append(byte) }
                await store.refreshStatus()
                let j = J(try? JSONSerialization.jsonObject(with: data))
                throw APIError(message: j["error"].str.isEmpty ? "Request failed" : j["error"].str, status: http?.statusCode ?? 0, code: "")
            }
            if let newID = Int(http?.value(forHTTPHeaderField: "X-Chat-Id") ?? "") { chatID = newID }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if byte == 32 || byte == 10 { show(String(decoding: data, as: UTF8.self)) }
            }
            show(data.isEmpty ? "(empty reply)" : String(decoding: data, as: UTF8.self))
        } catch {
            messages = before
            draft = text; images = sentImages; files = sentFiles
            store.problem = error.localizedDescription
        }
        loading = false
        // The title is made just after the answer.
        if title.isEmpty && chatID != 0 {
            try? await Task.sleep(for: .seconds(5))
            if let r = try? await store.api("/api/chats/\(chatID)") { title = r["title"].str }
        }
    }
}

struct ChatList: View {
    @Environment(Store.self) private var store
    let current: Int
    let open: (Int) -> Void
    @State private var chats: [J] = []
    @State private var search = ""
    @State private var renaming: J?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if chats.isEmpty { Note("No saved chats yet") }
                ForEach(chats.filter { search.isEmpty || $0["title"].str.localizedCaseInsensitiveContains(search) }) { chat in
                    Button { open(chat["id"].int) } label: {
                        VStack(alignment: .leading) {
                            Text(chat["title"].str).bold(chat["id"].int == current)
                            Note("\(whenText(chat["updated_at"].str)) · \(chat["count"].int) messages")
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            Task {
                                await store.run("/api/chats/\(chat.id)", "DELETE")
                                if chat["id"].int == current { open(0) } else { await load() }
                            }
                        }
                        Button("Rename") { newName = chat["title"].str; renaming = chat }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { GlowBackground() }
            .searchable(text: $search, prompt: "Search chats")
            .navigationTitle("Chats")
            .alert("Chat name", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let chat = renaming { Task { await store.run("/api/chats/\(chat.id)", "PATCH", ["title": newName]); await load() } }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task { await load() }
    }

    private func load() async {
        if let r = await store.run("/api/chats") { chats = r["chats"].arr }
    }
}

struct MemoryView: View {
    @Environment(Store.self) private var store
    @State private var items: [J] = []
    @State private var add = ""
    @State private var scanning = false
    @State private var editing: J?
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("e.g. I'm in final year B.Tech", text: $add)
                    Button("Remember", systemImage: "plus") {
                        Task { if await store.run("/api/memory", "POST", ["fact": add]) != nil { add = ""; await load() } }
                    }.disabled(add.isEmpty)
                    Button(scanning ? "Learning…" : "Learn from my chats", systemImage: "arrow.clockwise") {
                        Task {
                            scanning = true
                            if let r = await store.run("/api/memory/scan", "POST") { store.problem = "Learned \(r["added"].int) new things"; await load() }
                            scanning = false
                        }
                    }.disabled(scanning)
                }
                ForEach(items) { item in
                    VStack(alignment: .leading) {
                        Text(item["fact"].str)
                        Note((item["source"].str == "manual" ? "Added by you" : "Learned in chat") + " · " + whenText(item["created_at"].str))
                    }
                    .swipeActions {
                        Button("Forget", role: .destructive) { Task { await store.run("/api/memory/\(item.id)", "DELETE"); await load() } }
                        Button("Edit") { draft = item["fact"].str; editing = item }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { GlowBackground() }
            .navigationTitle("My memory")
            .alert("Edit", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Fact", text: $draft)
                Button("Save") {
                    if let item = editing { Task { await store.run("/api/memory/\(item.id)", "PATCH", ["fact": draft]); await load() } }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task(id: store.stamps["memory"]) { await load() }
    }

    private func load() async {
        if let r = await store.run("/api/memory") { items = r["memory"].arr }
    }
}
