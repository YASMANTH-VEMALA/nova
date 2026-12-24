import SwiftUI

struct AgentChatsView: View {
    @Environment(Store.self) private var store
    var personID: Int?
    @State private var chats: [J] = []
    @State private var opened: Int?

    var body: some View {
        Page {
            if let personID {
                Button("New chat about this person", systemImage: "plus") { Task { await create(personID) } }.buttonStyle(.glassProminent)
            } else {
                Menu("New chat") {
                    Button("General chat") { Task { await create(nil) } }
                    ForEach(store.people) { p in Button("About \(p["name"].str)") { Task { await create(p["id"].int) } } }
                }.buttonStyle(.glassProminent)
                NavigationLink("Manage agents") { AgentsView() }.buttonStyle(.glass)
            }
            if chats.isEmpty { Note("No chats yet.") }
            ForEach(chats) { chat in
                Card {
                    HStack {
                        Button { opened = chat["id"].int } label: {
                            VStack(alignment: .leading) {
                                Text(chat["title"].str)
                                Note((chat["person"].str.isEmpty ? "" : chat["person"].str + " · ") + whenText(chat["updated_at"].str))
                            }
                        }.buttonStyle(.plain)
                        Spacer()
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await store.run("/api/agent-chats/\(chat.id)", "DELETE"); await load() }
                        }.labelStyle(.iconOnly)
                    }
                }
            }
        }
        .navigationTitle("Agent chats")
        .navigationDestination(item: $opened) { AgentChatView(chatID: $0) }
        .task { await load() }
    }

    private func load() async {
        let query = personID.map { "?person_id=\($0)" } ?? ""
        if let r = await store.run("/api/agent-chats\(query)") { chats = r["chats"].arr }
    }

    private func create(_ person: Int?) async {
        let body: [String: Any] = ["person_id": person.map { $0 as Any } ?? NSNull()]
        if let r = await store.run("/api/agent-chats", "POST", body) { opened = r["id"].int; await load() }
    }
}

struct AgentChatView: View {
    @Environment(Store.self) private var store
    let chatID: Int
    @AppStorage("planMode") private var mode = "coach"
    @State private var chat = J(nil)
    @State private var personID = 0
    @State private var messages: [ChatMessage] = []
    @State private var proposals: [J] = []
    @State private var draft = ""
    @State private var images: [UIImage] = []
    @State private var loading = false
    @State private var title = ""

    var body: some View {
        Page {
            TextField("Chat title", text: $title).font(.headline)
                .onSubmit { Task { await store.run("/api/agent-chats/\(chatID)", "PATCH", ["title": title]) } }
            Chips(options: [("coach", "Coach"), ("friend", "Friend"), ("strategist", "Strategist")], selected: $mode)
            if messages.isEmpty { Note("Ask for a summary of a chat history, what they might do next, or say \"make an agent that...\".") }
            ForEach(messages) { m in
                Card {
                    Note(m.role == "user" ? "Me" : "Agents")
                    Text(m.content).textSelection(.enabled)
                    if !m.files.isEmpty { Note("Used: " + m.files.joined(separator: ", ")) }
                }
            }
            if loading { HStack { ProgressView(); Note("Working. Reviews can take up to a minute.") } }
            if !proposals.isEmpty {
                Card(title: "Suggested changes") {
                    ForEach(Array(proposals.enumerated()), id: \.offset) { index, p in
                        HStack {
                            Text(describe(p)).font(.footnote)
                            Spacer()
                            Button("Accept") { Task { await accept(p, index) } }.buttonStyle(.borderedProminent)
                            Button("Dismiss", systemImage: "xmark") { proposals.remove(at: index) }.labelStyle(.iconOnly)
                        }
                    }
                }
            }
        }
        .defaultScrollAnchor(.bottom)
        .navigationTitle(chat["person"].str.isEmpty ? "Agents" : chat["person"].str)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading) {
                PhotoStrip(images: $images)
                HStack {
                    TextField("Ask the orchestrator", text: $draft, axis: .vertical).lineLimit(1...5).padding(12).glassEffect(.regular, in: .rect(cornerRadius: 22))
                    Button("Send", systemImage: "arrow.up") { Task { await send() } }.labelStyle(.iconOnly).buttonStyle(.glassProminent).disabled(loading)
                }
            }.padding(.horizontal).padding(.vertical, 8)
        }
        .task { await load() }
    }

    private func describe(_ p: J) -> String {
        switch p["type"].str {
        case "set_step_status": return "Mark \"\(p["step"].str)\" as \(p["status"].str)"
        case "add_step": return "Add step: \(p["title"].str)"
        case "add_note": return "Add note: \(p["text"].str)"
        case "add_plan": return "Add plan: \(p["title"].str) \(p["date"].str)"
        case "set_goal": return "Change goal to: \(p["goal"].str)"
        case "create_agent": return "Create agent \"\(p["name"].str)\""
        default: return "Change"
        }
    }

    private func load() async {
        guard messages.isEmpty, let r = await store.run("/api/agent-chats/\(chatID)") else { return }
        chat = r["chat"]
        personID = chat["person_id"].int
        title = chat["title"].str
        messages = r["messages"].arr.map { ChatMessage(role: $0["role"].str, content: $0["content"].str, files: $0["used"].arr.map(\.str)) }
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if loading || (text.isEmpty && images.isEmpty) { return }
        let sent = images
        messages.append(ChatMessage(role: "user", content: text.isEmpty ? "(screenshot)" : text))
        draft = ""; images = []; proposals = []; loading = true
        let body: [String: Any] = ["message": text, "mode": mode, "images": sent.compactMap { jpegDataURL($0, maxSide: 1200, quality: 0.75) }]
        if let r = await store.run("/api/agent-chats/\(chatID)/message", "POST", body) {
            messages.append(ChatMessage(role: "assistant", content: r["reply"].str, files: r["used"].arr.map(\.str)))
            proposals = r["proposals"].arr
            if r["person"].exists { personID = r["person"]["id"].int }
            if !r["title"].str.isEmpty { title = r["title"].str }
        } else {
            draft = text; images = sent
        }
        loading = false
    }

    private func accept(_ p: J, _ index: Int) async {
        let done: J?
        if p["type"].str == "create_agent" {
            done = await store.run("/api/agents", "POST", ["name": p["name"].str, "description": p["description"].str, "instructions": p["instructions"].str])
        } else if personID != 0 {
            done = await store.run("/api/people/\(personID)/apply", "POST", ["proposal": p.dict])
        } else {
            store.problem = "This chat isn't about a person yet"
            return
        }
        if done != nil && proposals.indices.contains(index) { proposals.remove(at: index); store.say("Done") }
    }
}

struct AgentsView: View {
    @Environment(Store.self) private var store
    @State private var agents: [J] = []
    @State private var name = ""
    @State private var about = ""
    @State private var instructions = ""

    var body: some View {
        Page {
            Note("The orchestrator calls these only when a question needs them.")
            ForEach(agents) { agent in
                NavigationLink {
                    AgentEditor(agent: agent) { Task { await load() } }
                } label: {
                    Card {
                        Text(agent["name"].str + (agent["builtin"].bool ? " (built in)" : "")).font(.headline)
                        Note(agent["description"].str)
                    }
                }.buttonStyle(.plain)
            }
            Card(title: "New agent") {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                TextField("What it is for", text: $about).textFieldStyle(.roundedBorder)
                TextField("What it should look at and how it should answer", text: $instructions, axis: .vertical).lineLimit(3...8).textFieldStyle(.roundedBorder)
                Button("Create agent") {
                    Task {
                        if await store.run("/api/agents", "POST", ["name": name, "description": about, "instructions": instructions]) != nil {
                            name = ""; about = ""; instructions = ""; await load()
                        }
                    }
                }.buttonStyle(.glassProminent)
            }
        }
        .navigationTitle("Agents")
        .task { await load() }
    }

    private func load() async {
        if let r = await store.run("/api/agents") { agents = r["agents"].arr }
    }
}

struct AgentEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let agent: J
    let changed: () -> Void
    @State private var name = ""
    @State private var about = ""
    @State private var instructions = ""
    @State private var model = ""
    @State private var confirm = false

    var body: some View {
        Page {
            Card {
                if !agent["builtin"].bool {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                    TextField("What it is for", text: $about).textFieldStyle(.roundedBorder)
                }
                Note("Instructions")
                TextField("Instructions", text: $instructions, axis: .vertical).textFieldStyle(.roundedBorder)
                Note("Model (leave empty for the default)")
                TextField("Model", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                Button("Save") {
                    var body: [String: Any] = ["instructions": instructions, "model": model]
                    if !agent["builtin"].bool { body["name"] = name; body["description"] = about }
                    Task { if await store.run("/api/agents/\(agent.id)", "PATCH", body) != nil { store.say("Saved"); changed() } }
                }.buttonStyle(.glassProminent)
                if !agent["builtin"].bool {
                    Button("Delete agent", role: .destructive) { confirm = true }
                        .confirmationDialog("Delete this agent?", isPresented: $confirm, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                Task { if await store.run("/api/agents/\(agent.id)", "DELETE") != nil { changed(); dismiss() } }
                            }
                        }
                }
            }
        }
        .navigationTitle(agent["name"].str)
        .onAppear { name = agent["name"].str; about = agent["description"].str; instructions = agent["instructions"].str; model = agent["model"].str }
    }
}
