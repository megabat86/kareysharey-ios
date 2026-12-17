import SwiftUI

struct RecordsView: View {
    var body: some View {
        Screen("Records") {
            ContentUnavailableView {
                Label("Pet records", systemImage: "folder")
            } description: {
                Text("Clinical records, invoices and correspondence are on the website. Recent doses are in Upcoming under History.")
            } actions: {
                Link("Open KareySharey", destination: URL(string: "https://kareysharey.com")!)
            }
        }
    }
}
