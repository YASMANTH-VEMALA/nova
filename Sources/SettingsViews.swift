import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @AppStorage("faceID") private var faceID = true
    var body: some View {
        NavigationStack {
            List {
                Group {
                Toggle(isOn: $faceID) { Label("Lock with Face ID", systemImage: "faceid") }
                NavigationLink { AgentChatsView() } label: { Label("Agents", systemImage: "sparkles") }
                NavigationLink { DocsView() } label: { Label("Docs", systemImage: "doc.text") }
                NavigationLink { CostView() } label: { Label("Models and cost", systemImage: "gauge") }
                NavigationLink { ProfileView() } label: { Label("Profile and rules", systemImage: "person.crop.circle") }
                NavigationLink { AppearanceView() } label: { Label("Appearance", systemImage: "paintpalette") }
                NavigationLink { SecurityView() } label: { Label("Security", systemImage: "lock.shield") }
                NavigationLink { SystemView() } label: { Label("System", systemImage: "power") }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background { GlowBackground() }
            .navigationTitle("Settings")
        }
        .environment(\.flatCards, true)
    }
}

struct DocsView: View {
    @Environment(Store.self) private var store
    @State private var docs: [J] = []
    @State private var images: [UIImage] = []
    @State private var asSkill = false
    @State private var importing = false
    @State private var progress = ""
    @State private var deleting: J?

    var body: some View {
        Page {
            Card {
                Note("Stored encrypted. Used automatically when relevant.")
                Toggle("Add as a skill (guides how replies are written)", isOn: $asSkill)
                Button("Upload PDFs or text files", systemImage: "square.and.arrow.up") { importing = true }.buttonStyle(.glassProminent)
                PhotoStrip(images: $images)
                if !images.isEmpty { Button("Upload these photos") { Task { await uploadImages() } } }
                if !progress.isEmpty { HStack { ProgressView(); Note(progress) } }
            }
            .disabled(!progress.isEmpty)
            if docs.isEmpty { Note("No documents yet") }
            ForEach(docs) { doc in
                Card {
                    Text(doc["name"].str)
                    Note((doc["pages"].int > 0 ? "\(doc["pages"].int) pages · " : "") + "\(doc["chunk_count"].int) parts")
                    HStack {
                        Button(doc["role"].str == "skill" ? "Skill" : "Reference") {
                            Task { await store.run("/api/documents/\(doc.id)", "PATCH", ["role": doc["role"].str == "skill" ? "reference" : "skill"]); await load() }
                        }.buttonStyle(.bordered)
                        Spacer()
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = doc }.labelStyle(.iconOnly)
                    }
                }
            }
        }
        .navigationTitle("Docs")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .plainText], allowsMultipleSelection: true) { result in
            if let urls = try? result.get() { Task { await uploadFiles(urls) } }
        }
        .confirmationDialog("Delete this document?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let doc = deleting { Task { await store.run("/api/documents/\(doc.id)", "DELETE"); await load() } }
            }
        }
        .task(id: store.stamps["docs"]) { await load() }
    }

    private func load() async {
        if let r = await store.run("/api/documents") { docs = r["documents"].arr }
    }

    private func send(_ fields: [String: String], file: (name: String, data: Data)? = nil) async {
        var all = fields
        if asSkill { all["role"] = "skill" }
        do { let r = try await store.upload(fields: all, file: file); store.say("Added \(r["name"].str)") }
        catch { store.problem = error.localizedDescription }
    }

    private func uploadFiles(_ urls: [URL]) async {
        for url in urls {
            let name = url.lastPathComponent
            progress = "Reading \(name)"
            guard let doc = try? readDocument(url) else { store.problem = "Couldn't read \(name)"; continue }
            if !doc.text.isEmpty && doc.text.utf8.count < 4_000_000 {
                await send(["name": name, "text": doc.text, "pages": String(doc.pages)])
            } else if doc.data.count <= 4 * 1024 * 1024 {
                await send([:], file: (name, doc.data))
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
            if let url = jpegDataURL(image, maxSide: 1600, quality: 0.85) { await send(["name": "Image", "image": url]) }
        }
        images = []
        progress = ""
        await load()
    }
}

struct CostView: View {
    @Environment(Store.self) private var store
    @State private var data = J(nil)
    @State private var daily = ""
    @State private var monthly = ""

    var body: some View {
        List {
            Group {
            if data.exists {
                let settings = data["settings"]
                let enabled = data["models"].arr.filter { $0["enabled"].bool }
                Section("AI switch") {
                    Toggle(settings["ai_enabled"].bool ? "AI is on" : "AI is off",
                           isOn: Binding(get: { settings["ai_enabled"].bool }, set: { on in Task { await act(["action": "set_enabled", "on": on]) } }))
                }
                Section("Spending limits (dollars, 0 = none)") {
                    HStack { Text("Per day"); TextField("0", text: $daily).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Note("\(money(data["spend"]["day"].num)) spent today")
                    HStack { Text("Per month"); TextField("0", text: $monthly).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Note("\(money(data["spend"]["month"].num)) spent this month")
                    Button("Save limits") { Task { await act(["action": "set_limits", "daily": Double(daily) ?? 0, "monthly": Double(monthly) ?? 0]) } }
                }
                Section("Usage") {
                    ForEach([("today", "Today"), ("week", "Last 7 days"), ("month", "This month"), ("all", "All time")], id: \.0) { key, label in
                        row(label, "\(data["totals"][key]["calls"].int) calls", data["totals"][key]["cost"].num)
                    }
                }
                Section("Cost per day, last 14 days") {
                    ForEach(Array(data["daily"].arr.enumerated()), id: \.offset) { _, d in row(d["day"].str, "\(d["calls"].int) calls", d["cost"].num) }
                }
                Section("This month by feature") {
                    ForEach(Array(data["by_feature"].arr.enumerated()), id: \.offset) { _, f in row(f["label"].str, "\(f["calls"].int) calls", f["cost"].num) }
                }
                Section("All time by model") {
                    ForEach(Array(data["by_model"].arr.enumerated()), id: \.offset) { _, m in row(m["model"].str, "\(m["calls"].int) calls", m["cost"].num) }
                }
                Section("Which model does what") {
                    modelPicker("Default", current: settings["default_model"].str, models: enabled) { ["action": "set_model", "model": $0] }
                    ForEach(data["features"].dict.keys.filter { $0 != "other" }.sorted(), id: \.self) { key in
                        modelPicker(data["features"][key].str, current: settings["feature_models"][key].str, models: enabled) {
                            ["action": "set_feature_model", "feature": key, "model": $0]
                        }
                    }
                }
                Section("Models") {
                    Button("Refresh prices") { Task { await act(["action": "refresh_models"]) } }
                    ForEach(data["models"].arr) { m in
                        Toggle(isOn: Binding(get: { m["enabled"].bool }, set: { on in Task { await act(["action": "toggle_model", "model": m.id, "on": on]) } })) {
                            VStack(alignment: .leading) {
                                Text(m.id).font(.footnote.monospaced())
                                Note("\(money(m["input_per_m"].num)) / \(money(m["output_per_m"].num)) per M")
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { GlowBackground() }
        .navigationTitle("Models and cost")
        .task { await load(fill: true) }
    }

    private func money(_ v: Double) -> String { v == 0 ? "$0" : String(format: v < 0.01 ? "$%.4f" : "$%.2f", v) }

    private func row(_ title: String, _ detail: String, _ cost: Double) -> some View {
        HStack {
            VStack(alignment: .leading) { Text(title); Note(detail) }
            Spacer()
            Text(money(cost)).bold()
        }
    }

    private func modelPicker(_ label: String, current: String, models: [J], body: @escaping (String) -> [String: Any]) -> some View {
        Picker(label, selection: Binding(get: { current }, set: { value in Task { await act(body(value)) } })) {
            Text("Default").tag("")
            ForEach(models) { Text($0.id).tag($0.id) }
            if !current.isEmpty && !models.contains(where: { $0.id == current }) { Text(current).tag(current) }
        }
    }

    private func load(fill: Bool) async {
        guard let r = await store.run("/api/ai") else { return }
        data = r
        if fill { daily = r["settings"]["daily_limit"].str; monthly = r["settings"]["monthly_limit"].str }
    }

    private func act(_ body: [String: Any]) async {
        if await store.run("/api/ai", "POST", body) != nil { store.say("Saved") }
        await load(fill: false)
    }
}

struct ProfileView: View {
    @Environment(Store.self) private var store
    @State private var profile = ""
    @State private var style = ""
    @State private var rules = ""
    @State private var saved: [String]?

    private var current: [String] { [profile, style, rules] }

    var body: some View {
        Page {
            Card {
                Note("Who I am (used in every reply)")
                TextField("Name, city, what I study, my projects", text: $profile, axis: .vertical).lineLimit(4...12).softField()
                Note("How I text")
                TextField("Short replies, lowercase, Telugu and English mix", text: $style, axis: .vertical).lineLimit(2...8).softField()
                Note("My rules, one per line")
                TextField("Never double text", text: $rules, axis: .vertical).lineLimit(3...12).softField()
                Note("Saves by itself.")
            }
        }
        .navigationTitle("Profile")
        .task {
            guard let r = await store.run("/api/me") else { return }
            profile = r["profile"].str; style = r["style"].str; rules = r["rules"].str
            saved = current
        }
        .task(id: current) {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { await save() }
        }
        .onDisappear { Task { await save() } }
    }

    private func save() async {
        // saved stays nil until the profile has loaded, so an empty screen never overwrites it.
        guard let old = saved, old != current else { return }
        let sending = current
        if await store.run("/api/me", "PUT", ["profile": sending[0], "style": sending[1], "rules": sending[2]]) != nil { saved = sending }
    }
}

struct AppearanceView: View {
    @AppStorage("appTheme") private var theme = "black"
    var body: some View {
        Page {
            ForEach(Theme.all) { t in
                Button { theme = t.id } label: {
                    HStack {
                        Circle().fill(t.background).frame(width: 28)
                            .overlay(Circle().stroke(t.accent, lineWidth: 3))
                        Text(t.name)
                        Spacer()
                        if theme == t.id { Image(systemName: "checkmark") }
                    }
                    .contentShape(.rect)
                }.buttonStyle(.plain).padding(.vertical, 8)
            }
            Note("For voice input, use the microphone on the iPhone keyboard.")
        }
        .navigationTitle("Appearance")
    }
}

/// Asks for the PIN in an alert, then runs the action with it.
struct PinAction {
    let title: String
    let run: @MainActor (String) async throws -> Void
}

struct PinPrompt: ViewModifier {
    @Environment(Store.self) private var store
    @Binding var action: PinAction?
    @State private var pin = ""
    func body(content: Content) -> some View {
        content.alert(action?.title ?? "", isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } })) {
            SecureField("PIN", text: $pin).keyboardType(.numberPad)
            Button("Confirm") {
                let run = action?.run
                let value = pin
                pin = ""
                Task {
                    do { try await run?(value) } catch { store.problem = error.localizedDescription; await store.refreshStatus() }
                }
            }
            Button("Cancel", role: .cancel) { pin = "" }
        }
    }
}

struct SecurityView: View {
    @Environment(Store.self) private var store
    @State private var action: PinAction?
    @State private var token = ""

    private let policies = [
        ("escalate", "Wait longer each time", "Every 5 wrong PINs: 15 min, then 1 hour, then 24 hours."),
        ("hard", "Lock until PIN is changed", "After 10 wrong PINs, locked until APP_PIN changes in Vercel."),
        ("destroy", "Destroy all data", "After 10 wrong PINs, everything is erased.")
    ]

    var body: some View {
        Page {
            Card {
                Button("Lock now", systemImage: "lock") {
                    Task { await store.run("/api/auth/lock", "POST"); await store.refreshStatus() }
                }.buttonStyle(.glassProminent)
                Note("Locks every device.")
            }
            Card(title: "When the wrong PIN is entered") {
                ForEach(policies, id: \.0) { p in
                    Button {
                        if store.status["policy"].str != p.0 {
                            action = PinAction(title: "Change rule to \(p.1)") { pin in
                                try await store.api("/api/system", "POST", ["action": "policy", "pin": pin, "policy": p.0], signal: false)
                                await store.refreshStatus()
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) { Text(p.1); Note(p.2) }
                            Spacer()
                            if store.status["policy"].str == p.0 { Image(systemName: "checkmark") }
                        }
                    }.buttonStyle(.plain)
                }
            }
            Card(title: "iPhone Shortcut key") {
                if !token.isEmpty {
                    Text(token).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("Copy") { store.copy(token) }
                    Note("Shown only this once. Paste it into every Shortcut.")
                }
                Button(store.status["has_token"].bool ? "New key (old one stops working)" : "Create key", systemImage: "key") {
                    action = PinAction(title: "Create a Shortcut key") { pin in
                        token = try await store.api("/api/system", "POST", ["action": "token", "pin": pin], signal: false)["token"].str
                        await store.refreshStatus()
                    }
                }
                if store.status["has_token"].bool {
                    Button("Remove key", role: .destructive) {
                        action = PinAction(title: "Remove the Shortcut key") { pin in
                            try await store.api("/api/system", "POST", ["action": "revoke_token", "pin": pin], signal: false)
                            token = ""
                            await store.refreshStatus()
                        }
                    }
                }
            }
        }
        .navigationTitle("Security")
        .modifier(PinPrompt(action: $action))
    }
}

struct SystemView: View {
    @Environment(Store.self) private var store
    @State private var confirmStop = false
    @State private var mode = "data"
    @State private var typed = ""
    @State private var action: PinAction?
    @State private var backup: URL?

    var body: some View {
        Page {
            Card(title: "Running") {
                Button("Stop system", systemImage: "power") { confirmStop = true }
                    .confirmationDialog("Freeze the app, AI and Shortcut until you start again with your PIN?", isPresented: $confirmStop, titleVisibility: .visible) {
                        Button("Stop", role: .destructive) {
                            Task { await store.run("/api/system", "POST", ["action": "stop"]); await store.refreshStatus() }
                        }
                    }
                Note("Your data is kept.")
            }
            Card(title: "Backup") {
                Button("Download a backup", systemImage: "arrow.down.doc") {
                    action = PinAction(title: "Download backup") { pin in
                        let request = try store.request("/api/system/export", method: "POST", body: ["pin": pin])
                        let data = try await store.send(request, signal: false)
                        let url = URL.temporaryDirectory.appending(path: "copilot-backup.json")
                        try data.write(to: url, options: [.atomic, .completeFileProtection])
                        backup = url
                    }
                }
                if let backup { ShareLink("Save or share the backup", item: backup) }
                Note("The backup is not encrypted. Keep it somewhere private.")
            }
            Card(title: "Danger zone") {
                Note("Permanently erases your data. Download a backup first if you want one.")
                Picker("What to destroy", selection: $mode) {
                    Text("All data").tag("data")
                    Text("Data and tables").tag("tables")
                }.pickerStyle(.segmented)
                TextField("Type DESTROY", text: $typed).textInputAutocapitalization(.characters).autocorrectionDisabled().softField()
                Button("Destroy system", systemImage: "trash", role: .destructive) {
                    action = PinAction(title: "Enter PIN to destroy") { pin in
                        try await store.api("/api/system/destroy", "POST", ["pin": pin, "confirm": "DESTROY", "mode": mode], signal: false)
                        typed = ""
                        await store.refreshStatus()
                    }
                }.disabled(typed != "DESTROY")
            }
        }
        .navigationTitle("System")
        .modifier(PinPrompt(action: $action))
    }
}
