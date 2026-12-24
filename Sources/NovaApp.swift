import SwiftUI
import PhotosUI

@main
struct NovaApp: App {
    @State private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView().environment(store).preferredColorScheme(.dark)
        }
    }
}

struct Theme: Identifiable {
    let id: String
    let name: String
    let background: UInt
    let accent: UInt
    static let all = [
        Theme(id: "midnight", name: "Midnight", background: 0x0b0d12, accent: 0x7c9cff),
        Theme(id: "graphite", name: "Graphite", background: 0x0e0e0f, accent: 0xe4e4e7),
        Theme(id: "ocean", name: "Ocean", background: 0x071318, accent: 0x22d3ee),
        Theme(id: "forest", name: "Forest", background: 0x0a120d, accent: 0x4ade80),
        Theme(id: "ember", name: "Ember", background: 0x120d0a, accent: 0xfb923c),
        Theme(id: "violet", name: "Violet", background: 0x0f0c16, accent: 0xa78bfa)
    ]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? all[0] }
}

extension Color {
    init(hex: UInt) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct GlowBackground: View {
    @AppStorage("theme") private var theme = "midnight"
    var body: some View {
        let t = Theme.named(theme)
        ZStack {
            Color(hex: t.background)
            // Tints the whole screen, so no corner is left flat black.
            LinearGradient(colors: [Color(hex: t.accent).opacity(0.35), Color.purple.opacity(0.18), Color.pink.opacity(0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color(hex: t.accent).opacity(0.45)).frame(width: 320).blur(radius: 100).offset(x: -140, y: -300)
            Circle().fill(Color.purple.opacity(0.3)).frame(width: 300).blur(radius: 100).offset(x: 160, y: 40)
            Circle().fill(Color.pink.opacity(0.22)).frame(width: 300).blur(radius: 100).offset(x: -110, y: 330)
        }
        .ignoresSafeArea()
    }
}

/// Scrolling page with the glow behind it.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .background { GlowBackground() }
    }
}

extension EnvironmentValues {
    /// Settings pages draw their sections straight on the background.
    @Entry var flatCards = false
}

struct Card<Content: View>: View {
    @Environment(\.flatCards) private var flat
    var title = ""
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(title).font(.headline) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, flat ? 8 : 18)
        .padding(.horizontal, flat ? 0 : 18)
        .glassEffect(flat ? .identity : .regular, in: .rect(cornerRadius: 26))
    }
}

extension View {
    /// A see-through text box, instead of the system one that turns solid black.
    func softField() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10)
            .background(.white.opacity(0.09), in: .rect(cornerRadius: 14))
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(.secondary) }
}

struct Chips: View {
    let options: [(String, String)]
    @Binding var selected: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(options, id: \.0) { option in
                    Button(option.1) { selected = option.0 }
                        .buttonStyle(.bordered)
                        .tint(selected == option.0 ? .accentColor : .gray)
                }
            }
        }
    }
}

/// Photo picker that hands back UIImages, with removable thumbnails.
struct PhotoStrip: View {
    @Binding var images: [UIImage]
    var limit = 3
    @State private var picks: [PhotosPickerItem] = []
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 10))
                        .onTapGesture { if images.indices.contains(index) { images.remove(at: index) } }
                }
                if images.count < limit {
                    PhotosPicker(selection: $picks, maxSelectionCount: limit - images.count, matching: .images) {
                        Label("Photos", systemImage: "photo")
                    }.buttonStyle(.glass)
                }
            }
        }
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

struct RootView: View {
    @Environment(Store.self) private var store
    @AppStorage("theme") private var theme = "midnight"
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var store = store
        Group {
            if store.ready { MainTabs() } else { GateView() }
        }
        .tint(Color(hex: Theme.named(theme).accent))
        .overlay(alignment: .top) {
            if !store.toast.isEmpty { Text(store.toast).padding(12).glassEffect().padding(.top, 8) }
        }
        .alert("Nova", isPresented: Binding(get: { !store.problem.isEmpty }, set: { if !$0 { store.problem = "" } })) {
            Button("OK") {}
        } message: { Text(store.problem) }
        .sensoryFeedback(.success, trigger: store.toast) { _, new in !new.isEmpty }
        .onAppear { AppLock.lock(); if phase == .active { AppLock.promptIfNeeded() } }
        .onChange(of: phase) {
            if phase == .background { AppLock.lock() }
            if phase == .active { AppLock.promptIfNeeded() }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await store.refreshStatus()
            await store.poll()
        }
    }
}

struct MainTabs: View {
    @Environment(Store.self) private var store
    @State private var tab = 0
    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house", value: 0) { HomeView(askNova: { tab = 1 }) }
            Tab("Chat", systemImage: "sparkles", value: 1) { ChatView() }
            Tab("People", systemImage: "person.2", value: 2) { PeopleView() }
            Tab("Settings", systemImage: "gearshape", value: 3) { SettingsView() }
        }
        .sensoryFeedback(.selection, trigger: tab)
        .task(id: store.stamps["people"]) { await store.refreshPeople() }
    }
}

struct GateView: View {
    @Environment(Store.self) private var store
    @State private var address = ""
    @State private var pin = ""
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Page {
                if store.server.isEmpty {
                    Card(title: "Your Copilot server") {
                        Note("Type or paste the address of your Copilot web app, then tap Connect.")
                        TextField("Server address", text: $address)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            .softField()
                        Button("Connect") { store.setServer(address); Task { await store.refreshStatus() } }
                            .buttonStyle(.glassProminent)
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else {
                    gate
                    Button("Change server address") { address = store.server; store.setServer("") }.font(.footnote)
                }
            }
            .navigationTitle("Nova")
        }
    }

    @ViewBuilder private var gate: some View {
        let s = store.status
        if !s.exists {
            Card { ProgressView(); Button("Try again") { Task { await store.refreshStatus() } } }
        } else if !s["configured"].bool {
            Card(title: "Setup needed") { Note(s["error"].str) }
        } else if s["hard_locked"].bool {
            Card(title: "Locked") { Note("Too many wrong PINs. Change APP_PIN in Vercel and redeploy to unlock.") }
        } else {
            Card(title: s["unlocked"].bool ? "System stopped. Enter PIN to start." : "Enter PIN") {
                SecureField("6-digit PIN", text: $pin).keyboardType(.numberPad)
                Button(busy ? "Checking…" : "Unlock") { Task { await submit() } }
                    .buttonStyle(.glassProminent).disabled(pin.count != 6 || busy)
                if !error.isEmpty { Note(error) }
            }
        }
    }

    private func submit() async {
        busy = true
        error = ""
        do {
            if store.status["unlocked"].bool {
                try await store.api("/api/system", "POST", ["action": "start", "pin": pin], signal: false)
            } else {
                try await store.api("/api/auth/unlock", "POST", ["pin": pin], signal: false)
            }
        } catch { self.error = error.localizedDescription }
        pin = ""
        await store.refreshStatus()
        busy = false
    }
}
