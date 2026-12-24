import SwiftUI
import PhotosUI

struct HomeView: View {
    @Environment(Store.self) private var store
    let askNova: () -> Void
    @State private var dates: [J] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var shots: [UIImage] = []
    @State private var showShotReply = false

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
    }

    var body: some View {
        NavigationStack {
            Page {
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.subheadline).foregroundStyle(.secondary)

                PhotosPicker(selection: $picks, maxSelectionCount: 3, matching: .images) {
                    tile("Reply from screenshot", "Pick a chat screenshot and get a reply", "photo.badge.plus")
                }
                .buttonStyle(.plain)

                Button(action: askNova) { tile("Ask Nova", "Chat about anything", "sparkles") }
                    .buttonStyle(.plain)

                NavigationLink { ReplyView() } label: {
                    Label("Type or paste a message instead", systemImage: "text.bubble").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)

                Card(title: "Coming up") {
                    if dates.isEmpty { Note("Nothing coming up") }
                    ForEach(Array(dates.prefix(4))) { item in
                        HStack {
                            Text(item["title"].str)
                            Spacer()
                            Note(niceDate(item["due_date"].str))
                        }
                    }
                    NavigationLink("All dates") { DatesView() }
                }
            }
            .navigationTitle(greeting)
            .navigationDestination(isPresented: $showShotReply) { ReplyView(startImages: shots) }
            .refreshable { await load() }
            .onAppear { Task { await load() } }
        }
        .task(id: store.stamps["dates"]) { await load() }
        .onChange(of: picks) {
            let chosen = picks
            if chosen.isEmpty { return }
            picks = []
            Task {
                var loaded: [UIImage] = []
                for item in chosen {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { loaded.append(image) }
                }
                if loaded.isEmpty { store.problem = "Couldn't open that photo."; return }
                shots = loaded
                showShotReply = true
            }
        }
    }

    private func tile(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.tint).frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 28)
        .contentShape(.rect)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
    }

    private func load() async {
        guard let r = try? await store.api("/api/reminders") else { return }
        dates = r["reminders"].arr
        await scheduleDateNotifications(dates)
    }
}
