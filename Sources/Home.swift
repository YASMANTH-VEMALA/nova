import SwiftUI

/// Left empty on purpose until we decide what goes here.
struct HomeView: View {
    @Environment(Store.self) private var store

    var body: some View {
        GlowBackground()
            // Date reminders are still kept up to date quietly.
            .task(id: store.stamps["dates"]) {
                guard let r = try? await store.api("/api/reminders") else { return }
                await scheduleDateNotifications(r["reminders"].arr)
            }
    }
}
