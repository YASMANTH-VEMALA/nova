import SwiftUI

@main
struct NovaApp: App {
    var body: some Scene {
        WindowGroup {
            RootView().preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            Tab("Chat", systemImage: "bubble.left.and.bubble.right") { ChatView() }
            Tab("Reminders", systemImage: "bell") { RemindersView() }
            Tab("Settings", systemImage: "gearshape") { SettingsView() }
        }
    }
}

struct GlowBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.06, blue: 0.10)
            glow(.purple, x: -140, y: -300)
            glow(.teal, x: 160, y: -20)
            glow(.pink, x: -100, y: 320)
        }
        .ignoresSafeArea()
    }

    private func glow(_ color: Color, x: CGFloat, y: CGFloat) -> some View {
        Circle().fill(color.opacity(0.7)).frame(width: 300).blur(radius: 90).offset(x: x, y: y)
    }
}

struct Message: Identifiable {
    let id = UUID()
    let text: String
    let isMe: Bool
}

struct ChatView: View {
    @State private var draft = ""
    @State private var messages = [
        Message(text: "Good morning! You have 2 reminders today.", isMe: false),
        Message(text: "What are they?", isMe: true),
        Message(text: "Call the bank at 11 am, and gym at 6 pm.", isMe: false)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(messages) { message in
                        Text(message.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .glassEffect(message.isMe ? .regular.tint(.purple.opacity(0.6)) : .regular,
                                         in: .rect(cornerRadius: 18))
                            .frame(maxWidth: .infinity, alignment: message.isMe ? .trailing : .leading)
                    }
                }
                .padding()
            }
            .defaultScrollAnchor(.bottom)
            .background { GlowBackground() }
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle("Nova")
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(["Plan my day", "Remind me", "Summarise notes"], id: \.self) { title in
                        Button(title) { send(title) }.buttonStyle(.glass)
                    }
                }
            }
            HStack {
                TextField("Ask anything", text: $draft)
                    .padding(12)
                    .glassEffect()
                    .onSubmit(sendDraft)
                Button("Send", systemImage: "arrow.up", action: sendDraft)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent)
            }
        }
        .padding()
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        send(text)
    }

    private func send(_ text: String) {
        messages.append(Message(text: text, isMe: true))
        messages.append(Message(text: "This is a sample reply. The real AI comes later.", isMe: false))
    }
}

struct GlassRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

struct RemindersView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack {
                    GlassRow(title: "Call the bank", detail: "Today, 11:00 am")
                    GlassRow(title: "Gym", detail: "Today, 6:00 pm")
                }
                .padding()
            }
            .background { GlowBackground() }
            .navigationTitle("Reminders")
        }
    }
}

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack {
                    GlassRow(title: "Assistant name", detail: "Nova")
                    GlassRow(title: "Voice replies", detail: "Off")
                }
                .padding()
            }
            .background { GlowBackground() }
            .navigationTitle("Settings")
        }
    }
}
