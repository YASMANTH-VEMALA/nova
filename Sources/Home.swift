import SwiftUI

/// The questions Nova wants answered about the people it keeps an eye on.
struct HomeView: View {
    @Environment(Store.self) private var store
    @State private var questions: [J] = []
    @State private var monitored: [J] = []
    @State private var loaded = false
    @State private var checking = false
    @State private var typing: J?
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            Page {
                if monitored.isEmpty {
                    Note("To monitor someone, open their profile in People and switch on Monitor.")
                } else {
                    Note("Monitoring: " + monitored.map { $0["name"].str }.joined(separator: ", ") + ". Checked every night around 10 PM.")
                    Button(checking ? "Checking…" : "Check now", systemImage: "sparkles") { Task { await check() } }
                        .buttonStyle(.glass).disabled(checking)
                }
                if loaded && questions.isEmpty { Note("No questions right now.") }
                ForEach(questions) { card($0) }
            }
            .navigationTitle("Questions")
            .task(id: store.stamps["questions"]) { await load() }
            .refreshable { await load() }
        }
        // Date reminders are still kept up to date quietly.
        .task(id: store.stamps["dates"]) {
            guard let r = try? await store.api("/api/reminders") else { return }
            await scheduleDateNotifications(r["reminders"].arr)
        }
        .alert("Your answer", isPresented: Binding(get: { typing != nil }, set: { if !$0 { typing = nil } }), presenting: typing) { q in
            TextField("Type here", text: $typed)
            Button("Save") {
                let text = typed
                typed = ""
                Task { if !text.isEmpty { await reply(q, ["answer": text]) } }
            }
            Button("Cancel", role: .cancel) { typed = "" }
        } message: { q in
            Text(q["question"].str)
        }
    }

    private func card(_ q: J) -> some View {
        let isAboutThem = q["kind"].str == "relationship"
        return Card {
            HStack {
                Note(q["person"].str)
                Spacer()
                Button("Skip", systemImage: "xmark") { Task { await reply(q, ["dismiss": true]) } }
                    .labelStyle(.iconOnly).foregroundStyle(.secondary)
            }
            Text(q["question"].str).font(.headline)
            ForEach(q["options"].arr.map(\.str), id: \.self) { option in
                choice(option) { Task { await reply(q, ["answer": option]) } }
            }
            if !isAboutThem { choice("Ask them naturally") { Task { await reply(q, ["ask": true]) } } }
            choice("Type my answer") { typing = q }
        }
    }

    private func choice(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.glass)
    }

    private func load() async {
        guard let r = try? await store.api("/api/questions") else { return }
        questions = r["questions"].arr
        monitored = r["monitored"].arr
        loaded = true
    }

    private func check() async {
        checking = true
        if let r = await store.run("/api/questions", "POST") {
            store.say(r["added"].int == 0 ? "Nothing new to ask" : "New questions added")
        }
        await load()
        checking = false
    }

    private func reply(_ q: J, _ body: [String: Any]) async {
        if await store.run("/api/questions/\(q["id"].int)", "POST", body) != nil {
            if body["dismiss"] == nil { store.say("Saved to memory") }
        }
        await load()
    }
}

/// On a person's profile: whether Nova keeps watch over them.
struct MonitorSwitch: View {
    @Environment(Store.self) private var store
    let personID: Int
    @State private var on = false

    var body: some View {
        Card {
            Toggle("Monitor", isOn: Binding(get: { on }, set: { value in
                on = value
                Task {
                    if await store.run("/api/people/\(personID)", "PATCH", ["monitor": value]) == nil { on = !value }
                }
            }))
            Note("Nova reads new chats every night and puts questions on Home.")
        }
        .task { if let r = try? await store.api("/api/people/\(personID)") { on = r["person"]["monitor"].bool } }
    }
}
