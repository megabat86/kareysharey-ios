import SwiftUI

struct FactoryView: View {
    var body: some View {
        Screen("Factory") {
            ContentUnavailableView {
                Label("The photo archive", systemImage: "photo.on.rectangle")
            } description: {
                Text("Explore photos and memories on the web.")
            } actions: {
                Link("Open the archive", destination: URL(string: "https://archive.kareysharey.com")!)
            }
        }
    }
}
