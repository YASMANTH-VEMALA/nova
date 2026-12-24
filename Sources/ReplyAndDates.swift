import SwiftUI

struct ReplyView: View {
    @Environment(Store.self) private var store
    var startImages: [UIImage] = []
    var startPerson = ""
    @State private var started = false
    @State private var person = ""
    @State private var message = ""
    @State private var goal = ""
    @State private var tone = "default"
    @State private var images: [UIImage] = []
    @State private var loading = false
    @State private var result = J(nil)

    private let tones = [("default", "Auto"), ("short", "Short"), ("friendly", "Friendly"), ("funny", "Funny"),
                         ("formal", "Formal"), ("flirty", "Flirty"), ("telugu", "Tenglish"), ("apology", "Sorry"), ("no", "Say no")]

    var body: some View {
        Page {
            form
            if result.exists { results }
        }
        .navigationTitle("Reply")
        .task {
            if started { return }
            started = true
            if person.isEmpty { person = startPerson }
            if startImages.isEmpty { return }
            images = startImages
            await draft()
        }
        .onChange(of: tone) { if result.exists { Task { await draft() } } }
    }

    private var form: some View {
        Card {
            Text("Who is it?").font(.subheadline)
            TextField("Name", text: $person).textFieldStyle(.roundedBorder)
            if !store.people.isEmpty {
                Chips(options: store.people.prefix(8).map { ($0["name"].str, $0["name"].str) }, selected: $person)
            }
            Text("Their message").font(.subheadline)
            TextField("Paste what they sent", text: $message, axis: .vertical).lineLimit(3...8).textFieldStyle(.roundedBorder)
            Text("Screenshots (up to 3)").font(.subheadline)
            PhotoStrip(images: $images)
            DisclosureGroup("Say something specific") {
                TextField("What do you want to say?", text: $goal).textFieldStyle(.roundedBorder)
            }
            Chips(options: tones, selected: $tone)
            Button { Task { await draft() } } label: {
                if loading { ProgressView().frame(maxWidth: .infinity) } else { Label("Draft reply", systemImage: "sparkles").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.glassProminent).disabled(loading)
        }
    }

    private var results: some View {
        Card {
            Note("Tap a reply to copy. Tap a tone to re-draft.")
            ForEach(Array(([result["reply"]] + result["alternatives"].arr).enumerated()), id: \.offset) { index, text in
                Button { store.copy(text.str) } label: {
                    VStack(alignment: .leading) {
                        Text(index == 0 ? "Best" : "Option \(index + 1)").font(.caption).foregroundStyle(.secondary)
                        Text(text.str).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.bordered)
            }
            if !result["new_facts"].arr.isEmpty { Note("Remembered about \(result["person"].str): " + result["new_facts"].arr.map(\.str).joined(separator: " · ")) }
            if !result["goal_note"].str.isEmpty { Note("Goal: " + result["goal_note"].str) }
            if !result["sources"].arr.isEmpty { Note("Used: " + result["sources"].arr.map(\.str).joined(separator: " · ")) }
            if !result["reminders"].arr.isEmpty { Note("Added to Dates: " + result["reminders"].arr.map { $0["title"].str }.joined(separator: " · ")) }
            Button("New message", systemImage: "plus") { message = ""; goal = ""; images = []; result = J(nil) }
        }
    }

    private func draft() async {
        if person.isEmpty && images.isEmpty { store.problem = "Who are you talking to? Or add a screenshot."; return }
        if message.isEmpty && images.isEmpty { store.problem = "Paste their message or add a screenshot."; return }
        loading = true
        result = J(nil)
        let body: [String: Any] = ["person": person, "message": message, "goal": goal, "tone": tone,
                                   "images": images.compactMap { jpegDataURL($0) }]
        if let r = await store.run("/api/assist", "POST", body) {
            result = r
            await store.refreshPeople()
        }
        loading = false
    }
}

struct DatesView: View {
    @Environment(Store.self) private var store
    @State private var items: [J] = []
    @State private var title = ""
    @State private var person = ""
    @State private var hasDate = false
    @State private var date = Date()

    var body: some View {
        Page {
            if items.isEmpty { Card { Note("Nothing coming up") } }
            ForEach(items) { item in
                Card {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item["title"].str)
                            Note(niceDate(item["due_date"].str) + (item["person"].str.isEmpty ? "" : " · " + item["person"].str))
                        }
                        Spacer()
                        Button("Done", systemImage: "checkmark") { Task { await store.run("/api/reminders/\(item.id)", "PATCH", ["done": true]); await load() } }
                        Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.run("/api/reminders/\(item.id)", "DELETE"); await load() } }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.bordered)
                }
            }
            Card(title: "Add") {
                TextField("e.g. Send Ravi the DSA notes", text: $title).textFieldStyle(.roundedBorder)
                TextField("Person (optional)", text: $person).textFieldStyle(.roundedBorder)
                Toggle("Has a date", isOn: $hasDate)
                if hasDate { DatePicker("Date", selection: $date, displayedComponents: .date) }
                Button("Add", systemImage: "plus") { Task { await add() } }.buttonStyle(.glassProminent)
            }
        }
        .navigationTitle("Dates")
        .refreshable { await load() }
        .task(id: store.stamps["dates"]) { await load() }
    }

    private func load() async {
        if let r = await store.run("/api/reminders") {
            items = r["reminders"].arr
            await scheduleDateNotifications(items)
        }
    }

    private func add() async {
        guard !title.isEmpty else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let body: [String: Any] = ["title": title, "due_date": hasDate ? f.string(from: date) : "", "person": person]
        if await store.run("/api/reminders", "POST", body) != nil {
            title = ""; person = ""; hasDate = false
            store.say("Added")
            await load()
        }
    }
}
