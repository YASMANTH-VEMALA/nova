import SwiftUI
import PhotosUI

@main
struct NovaApp: App {
    @State private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView().environment(store)
        }
    }
}

struct Theme: Identifiable {
    let id: String
    let name: String
    /// nil follows the iPhone's light or dark setting.
    let dark: Bool?
    let background: Color
    let accent: Color
    var scheme: ColorScheme? { dark.map { $0 ? .dark : .light } }

    static let all = [
        Theme(id: "black", name: "Black", dark: true, background: .black, accent: Color(hex: 0x8e8e93)),
        Theme(id: "white", name: "White", dark: false, background: .white, accent: Color(hex: 0x1c1c1e)),
        Theme(id: "auto", name: "Match iPhone", dark: nil, background: Color(uiColor: .systemBackground), accent: Color(hex: 0x8e8e93)),
        Theme(id: "midnight", name: "Midnight", dark: true, background: Color(hex: 0x0b0d12), accent: Color(hex: 0x7c9cff)),
        Theme(id: "ocean", name: "Ocean", dark: true, background: Color(hex: 0x071318), accent: Color(hex: 0x0e9fbd)),
        Theme(id: "forest", name: "Forest", dark: true, background: Color(hex: 0x0a120d), accent: Color(hex: 0x22a55a)),
        Theme(id: "ember", name: "Ember", dark: true, background: Color(hex: 0x120d0a), accent: Color(hex: 0xe0761f)),
        Theme(id: "violet", name: "Violet", dark: true, background: Color(hex: 0x0f0c16), accent: Color(hex: 0x8b6cf0))
    ]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? all[0] }
}

extension Color {
    init(hex: UInt) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// One plain colour behind every screen.
struct GlowBackground: View {
    @AppStorage("appTheme") private var theme = "black"
    var body: some View {
        Theme.named(theme).background.ignoresSafeArea()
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
        // Tapping empty space closes the keyboard. Buttons and fields still get their own taps.
        .contentShape(.rect)
        .onTapGesture { closeKeyboard() }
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
        .background(Color.primary.opacity(flat ? 0 : 0.04), in: .rect(cornerRadius: 26))
        .glassEffect(flat ? .identity : .regular, in: .rect(cornerRadius: 26))
    }
}

extension View {
    /// A see-through text box, instead of the system one that turns solid black.
    func softField() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 14))
    }
}

@MainActor func closeKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
    @AppStorage("appTheme") private var theme = "black"
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var store = store
        Group {
            if store.ready { MainTabs() } else { GateView() }
        }
        .tint(Theme.named(theme).accent)
        .preferredColorScheme(Theme.named(theme).scheme)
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
            Tab("Home", systemImage: "house", value: 0) { HomeView() }
            Tab("Chat", systemImage: "sparkles", value: 1) { ChatView() }
            Tab("People", systemImage: "person.2", value: 2) { PeopleView() }
            Tab("Settings", systemImage: "gearshape", value: 3) { SettingsView() }
        }
        .sensoryFeedback(.selection, trigger: tab)
        .task(id: store.stamps["people"]) { await store.refreshPeople() }
    }
}

/// The app logo with rounded corners.
struct LogoMark: View {
    var size: CGFloat = 96
    var body: some View {
        Image("Logo").resizable().frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.225))
            .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
    }
}

struct GateView: View {
    @Environment(Store.self) private var store
    @State private var address = ""
    @State private var pin = ""
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                LogoMark().padding(.top, 36)
                Text("Nova").font(.largeTitle.bold())
                if store.server.isEmpty { connect } else { gate }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { GlowBackground() }
    }

    private var connect: some View {
        VStack(spacing: 14) {
            Note("Type or paste the address of your Copilot web app, then tap Connect.")
            TextField("Server address", text: $address)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                .softField()
            Button("Connect") { store.setServer(address); Task { await store.refreshStatus() } }
                .buttonStyle(.glassProminent)
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @ViewBuilder private var gate: some View {
        let s = store.status
        if !s.exists {
            ProgressView()
            Button("Try again") { Task { await store.refreshStatus() } }
        } else if !s["configured"].bool {
            Note("Setup needed. " + s["error"].str)
        } else if s["hard_locked"].bool {
            Note("Too many wrong PINs. Change APP_PIN in Vercel and redeploy to unlock.")
        } else {
            keypad(s["unlocked"].bool ? "System stopped. Enter PIN to start." : "Enter your PIN")
        }
        Button("Change server address") { address = store.server; store.setServer("") }
            .font(.footnote).padding(.top, 6)
    }

    private func keypad(_ title: String) -> some View {
        VStack(spacing: 16) {
            Text(busy ? "Checking…" : title).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                ForEach(0..<6, id: \.self) { i in
                    Circle().fill(i < pin.count ? Color.primary : Color.primary.opacity(0.18)).frame(width: 13, height: 13)
                }
            }
            if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            VStack(spacing: 14) {
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]], id: \.self) { row in
                    HStack(spacing: 26) {
                        ForEach(row, id: \.self) { key($0) }
                    }
                }
            }
            .disabled(busy)
        }
    }

    @ViewBuilder private func key(_ label: String) -> some View {
        if label.isEmpty {
            Color.clear.frame(width: 72, height: 72)
        } else {
            Button { press(label) } label: {
                Group {
                    if label == "⌫" { Image(systemName: "delete.left") } else { Text(label) }
                }
                .font(.title).frame(width: 72, height: 72).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(label == "⌫" ? "Delete" : label)
        }
    }

    private func press(_ label: String) {
        if label == "⌫" { if !pin.isEmpty { pin.removeLast() }; return }
        guard pin.count < 6 else { return }
        error = ""
        pin.append(label)
        if pin.count == 6 { Task { await submit() } }
    }

    private func submit() async {
        busy = true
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
