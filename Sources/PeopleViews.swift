import SwiftUI

struct PeopleView: View {
    @Environment(Store.self) private var store
    @State private var name = ""
    @State private var adding = false
    @State private var search = ""

    private var shown: [J] {
        store.people.filter { search.isEmpty || $0["name"].str.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if store.people.isEmpty { Note("People are added automatically when you use Reply.") }
                    ForEach(shown) { person in
                        NavigationLink { PersonView(personID: person["id"].int) } label: { row(person) }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background { GlowBackground() }
            .searchable(text: $search, prompt: "Search people")
            .navigationTitle("People")
            .toolbar { Button("Add person", systemImage: "square.and.pencil") { adding = true } }
            .alert("Add a person", isPresented: $adding) {
                TextField("Name", text: $name)
                Button("Add") {
                    let new = name
                    name = ""
                    Task { if !new.isEmpty, await store.run("/api/people", "POST", ["name": new]) != nil { await store.refreshPeople() } }
                }
                Button("Cancel", role: .cancel) { name = "" }
            }
            .refreshable { await store.refreshPeople() }
        }
    }

    private func row(_ person: J) -> some View {
        HStack(spacing: 14) {
            Avatar(name: person["name"].str, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(person["name"].str).font(.headline).lineLimit(1)
                    Spacer()
                    Text(shortDay(person["updated_at"].str)).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(person["relationship"].str.isEmpty ? "No relationship set" : person["relationship"].str) · \(person["fact_count"].int) facts")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    /// Time for today, otherwise the day, like a chat list.
    private func shortDay(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let d = f.date(from: iso) else { return "" }
        if Calendar.current.isDateInToday(d) { return d.formatted(.dateTime.hour().minute()) }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }
}

struct Avatar: View {
    let name: String
    var size: CGFloat
    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.4, weight: .bold))
            .frame(width: size, height: size)
            .foregroundStyle(.white)
            .background(.tint, in: .circle)
    }
}

struct PersonView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let personID: Int

    @State private var detail = J(nil)
    @State private var goal = ""
    @State private var relationship = ""
    @State private var notes = ""
    @State private var summary = ""
    @State private var saved: [String: String] = [:]
    @State private var newFact = ""
    @State private var newStep = ""
    @State private var allDocs: [J] = []
    @State private var busy = false
    @State private var confirmForget = false
    @State private var confirmSuggest = false
    @State private var mergeTarget: J?
    @State private var section = "overview"
    @State private var edited = false

    private var fields: [String: String] { ["goal": goal, "relationship": relationship, "notes": notes, "summary": summary] }
    private var path: String { "/api/people/\(personID)" }

    var body: some View {
        Page {
            if detail.exists {
                header
                Picker("Section", selection: $section) {
                    Text("Overview").tag("overview")
                    Text("Plan").tag("plan")
                    Text("Timeline").tag("timeline")
                    Text("Memory").tag("memory")
                }
                .pickerStyle(.segmented)
                switch section {
                case "plan":
                    steps
                    plans
                case "timeline":
                    TimelineView(personID: personID)
                case "memory":
                    remembered
                    about
                    documents
                    danger
                default:
                    MonitorSwitch(personID: personID)
                    goalCard
                    summaryCard
                    ReviewCard(personID: personID)
                    recent
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(detail["person"]["name"].str)
        .task(id: store.stamps["people"]) { await load() }
        .task(id: fields) {
            // Save shortly after typing stops.
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { await save() }
        }
        .onDisappear { Task { await save() } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            Task {
                await save()
                if edited { edited = false; store.say("Saved") }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Avatar(name: detail["person"]["name"].str, size: 88)
            Text(detail["person"]["name"].str).font(.largeTitle.bold())
            if !relationship.isEmpty { Note(relationship) }
            HStack {
                NavigationLink { ReplyView(startPerson: detail["person"]["name"].str) } label: {
                    Text("Reply").frame(maxWidth: .infinity)
                }.buttonStyle(.glassProminent)
                NavigationLink { AgentChatsView(personID: personID) } label: {
                    Text("Ask agents").frame(maxWidth: .infinity)
                }.buttonStyle(.glass)
                Button { section = "timeline" } label: {
                    Text("Add note").frame(maxWidth: .infinity)
                }.buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var goalCard: some View {
        let all = detail["steps"].arr
        let done = all.filter { $0["status"].str == "done" }.count
        return Card(title: "My goal") {
            TextField("e.g. Meet this weekend", text: $goal, axis: .vertical).softField()
            if !all.isEmpty {
                ProgressView(value: Double(done), total: Double(all.count))
                if let next = all.first(where: { $0["status"].str != "done" }) { Note("Next: " + next["title"].str) }
            }
            Button("Open the plan") { section = "plan" }.font(.footnote)
        }
    }

    private var summaryCard: some View {
        Card(title: "Summary") {
            TextField("Updates by itself as you talk", text: $summary, axis: .vertical).softField()
        }
    }

    private var about: some View {
        Card(title: "About them") {
            Note("Relationship")
            TextField("Friend, manager, cousin", text: $relationship).softField()
            Note("My notes")
            TextField("Anything the assistant should always know", text: $notes, axis: .vertical).softField()
        }
    }

    private var steps: some View {
        Card(title: "Steps toward the goal") {
            ForEach(detail["steps"].arr) { step in
                HStack {
                    Button("Change status", systemImage: step["status"].str == "done" ? "checkmark.circle.fill" : step["status"].str == "doing" ? "circle.inset.filled" : "circle") {
                        let next = ["todo": "doing", "doing": "done", "done": "todo"][step["status"].str] ?? "todo"
                        Task { await stepAction(["action": "update", "step_id": step["id"].int, "status": next]) }
                    }.labelStyle(.iconOnly)
                    Text(step["title"].str)
                    Spacer()
                    Button("Delete", systemImage: "xmark") { Task { await stepAction(["action": "delete", "step_id": step["id"].int]) } }.labelStyle(.iconOnly)
                }
            }
            HStack {
                TextField("Add a step", text: $newStep).softField()
                Button("Add") {
                    let title = newStep
                    newStep = ""
                    Task { await stepAction(["action": "add", "title": title]) }
                }.disabled(newStep.isEmpty)
            }
            if !goal.isEmpty {
                Button(busy ? "Thinking…" : "Suggest steps", systemImage: "sparkles") {
                    if detail["steps"].arr.isEmpty { Task { await suggest() } } else { confirmSuggest = true }
                }
                .disabled(busy)
                .confirmationDialog("Replace the current steps?", isPresented: $confirmSuggest, titleVisibility: .visible) {
                    Button("Replace", role: .destructive) { Task { await suggest() } }
                }
            }
        }
    }

    private var plans: some View {
        Card(title: "Plans and dates") {
            if detail["plans"].arr.isEmpty { Note("None yet") }
            ForEach(detail["plans"].arr) { plan in
                Text(plan["title"].str + (plan["due_date"].str.isEmpty ? "" : " · " + niceDate(plan["due_date"].str))).strikethrough(plan["done"].bool)
            }
        }
    }

    private var remembered: some View {
        Card(title: "Remembered") {
            if detail["facts"].arr.isEmpty { Note("Nothing yet") }
            ForEach(detail["facts"].arr) { fact in
                HStack {
                    Text(fact["fact"].str)
                    Spacer()
                    Button("Delete", systemImage: "xmark") { Task { await store.run("/api/facts/\(fact.id)", "DELETE"); await load() } }.labelStyle(.iconOnly)
                }
            }
            HStack {
                TextField("Add a fact", text: $newFact).softField()
                Button("Add") {
                    Task { if await store.run(path, "PATCH", ["add_fact": newFact]) != nil { newFact = ""; await load() } }
                }.disabled(newFact.isEmpty)
            }
        }
    }

    private var documents: some View {
        Card(title: "PDFs that help this chat") {
            if detail["docs"].arr.isEmpty { Note("None linked yet") }
            ForEach(detail["docs"].arr) { doc in
                HStack {
                    Text(doc["name"].str)
                    Spacer()
                    Button("Unlink") { Task { await link(doc["id"].int, false) } }
                }
            }
            let free = allDocs.filter { d in !detail["docs"].arr.contains { $0.id == d.id } }
            if !free.isEmpty {
                Menu("Link a PDF…") {
                    ForEach(free) { doc in Button(doc["name"].str) { Task { await link(doc["id"].int, true) } } }
                }
            }
        }
    }

    private var recent: some View {
        Card(title: "Recent messages") {
            if detail["messages"].arr.isEmpty { Note("None yet") }
            ForEach(Array(detail["messages"].arr.enumerated()), id: \.offset) { _, m in
                Text("\(m["role"].str == "me" ? "Me" : detail["person"]["name"].str): \(m["content"].str)").font(.footnote)
            }
        }
    }

    private var danger: some View {
        VStack(alignment: .leading, spacing: 12) {
            let others = store.people.filter { $0["id"].int != personID }
            if !others.isEmpty {
                Menu("Same person under two names? Merge into…") {
                    ForEach(others) { other in Button(other["name"].str) { mergeTarget = other } }
                }
                .confirmationDialog("Merge into \(mergeTarget?["name"].str ?? "")? Everything moves there.",
                                    isPresented: Binding(get: { mergeTarget != nil }, set: { if !$0 { mergeTarget = nil } }), titleVisibility: .visible) {
                    Button("Merge", role: .destructive) {
                        if let target = mergeTarget {
                            Task {
                                if await store.run(path + "/merge", "POST", ["into_id": target["id"].int]) != nil { saved = fields; await store.refreshPeople(); dismiss() }
                            }
                        }
                    }
                }
            }
            Button("Forget this person", systemImage: "trash", role: .destructive) { confirmForget = true }
                .confirmationDialog("Forget this person and everything about them?", isPresented: $confirmForget, titleVisibility: .visible) {
                    Button("Forget", role: .destructive) {
                        Task {
                            saved = fields
                            if await store.run(path, "DELETE") != nil { await store.refreshPeople(); dismiss() }
                        }
                    }
                }
        }
    }

    private func load() async {
        guard let d = try? await store.api(path) else { return }
        // Never replace text that has not been saved yet.
        let clean = !detail.exists || fields == saved
        detail = d
        if clean {
            let p = d["person"]
            goal = p["goal"].str; relationship = p["relationship"].str; notes = p["notes"].str; summary = p["summary"].str
            saved = fields
        }
        if let r = try? await store.api("/api/documents") { allDocs = r["documents"].arr }
    }

    private func save() async {
        guard detail.exists, fields != saved else { return }
        let sending = fields
        let changed = sending.filter { saved[$0.key] != $0.value }
        if await store.run(path, "PATCH", changed) != nil { saved = sending; edited = true }
    }

    private func stepAction(_ body: [String: Any]) async {
        if await store.run(path + "/steps", "POST", body) != nil { await load() }
    }

    private func suggest() async {
        busy = true
        await save()
        await stepAction(["action": "generate"])
        busy = false
    }

    private func link(_ document: Int, _ linked: Bool) async {
        if await store.run(path + "/docs", "POST", ["document_id": document, "linked": linked]) != nil { await load() }
    }
}

struct TimelineView: View {
    @Environment(Store.self) private var store
    let personID: Int
    @State private var events: [J] = []
    @State private var next = ""
    @State private var kind = ""
    @State private var search = ""
    @State private var note = ""

    private let filters = [("", "All"), ("chat", "Chats"), ("step", "Steps"), ("note", "Notes"), ("ai_note", "AI notes"), ("plan", "Plans"), ("fact", "Memory"), ("doc", "PDFs")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search this timeline", text: $search).softField()
            Chips(options: filters, selected: $kind)
            HStack {
                TextField("Add a note to the timeline", text: $note).softField()
                Button("Add") {
                    Task { if await store.run("/api/people/\(personID)/events", "POST", ["text": note]) != nil { note = ""; await load(reset: true) } }
                }.disabled(note.count < 2)
            }
            if events.isEmpty { Note("Nothing yet") }
            ForEach(events) { event in row(event) }
            if !next.isEmpty { Button("Load older") { Task { await load(reset: false) } } }
        }
        .task(id: "\(kind)|\(search)|\(store.stamps["people"] ?? "")") {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { await load(reset: true) }
        }
    }

    private func row(_ event: J) -> some View {
        let chat = event["kind"].str == "chat" ? J(try? JSONSerialization.jsonObject(with: Data(event["body"].str.utf8))) : J(nil)
        return Card {
            Note("\(event["kind"].str.replacingOccurrences(of: "_", with: " ").capitalized) · \(whenText(event["created_at"].str))")
            if chat.exists {
                if !chat["them"].str.isEmpty { Text("− " + chat["them"].str) }
                if !chat["me"].str.isEmpty { Text((chat["draft"].bool ? "Suggested: " : "+ ") + chat["me"].str).foregroundStyle(.green) }
            } else {
                Text(event["title"].str)
                if !event["body"].str.isEmpty { Note(event["body"].str) }
            }
            if event["kind"].str == "note" {
                Button("Delete note", role: .destructive) {
                    Task { await store.run("/api/people/\(personID)/events?event_id=\(event.id)", "DELETE"); await load(reset: true) }
                }.font(.footnote)
            }
        }
    }

    private func load(reset: Bool) async {
        var parts = URLComponents()
        parts.queryItems = [URLQueryItem(name: "limit", value: "30")]
        if !kind.isEmpty { parts.queryItems?.append(URLQueryItem(name: "kind", value: kind)) }
        if !search.isEmpty { parts.queryItems?.append(URLQueryItem(name: "q", value: search)) }
        if !reset && !next.isEmpty { parts.queryItems?.append(URLQueryItem(name: "before", value: next)) }
        guard let r = await store.run("/api/people/\(personID)/events?\(parts.percentEncodedQuery ?? "")") else { return }
        events = reset ? r["events"].arr : events + r["events"].arr
        next = r["next"].int == 0 ? "" : r["next"].str
    }
}

struct ReviewCard: View {
    @Environment(Store.self) private var store
    let personID: Int
    @State private var review = J(nil)
    @State private var running = false

    private let parts = [("summary", "Summary"), ("profile", "Character"), ("trends", "Behaviour trends"),
                         ("works", "What works, what to change"), ("predictions", "What they may do next"), ("next_steps", "My next steps")]

    var body: some View {
        Card(title: "Review with agents") {
            Note(review.exists ? "Updated \(whenText(review["created_at"].str))" : "No review yet.")
            Button(running ? "Reading the history…" : (review.exists ? "Run again" : "Run review"), systemImage: "sparkles") {
                Task {
                    running = true
                    if let r = await store.run("/api/people/\(personID)/review", "POST") { review = r["review"] }
                    running = false
                }
            }.disabled(running)
            ForEach(parts, id: \.0) { part in
                if !review[part.0].str.isEmpty {
                    DisclosureGroup(part.1) { Text(review[part.0].str).font(.footnote).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
        }
        .task(id: store.stamps["people"]) { if let r = try? await store.api("/api/people/\(personID)/review") { review = r["review"] } }
    }
}
