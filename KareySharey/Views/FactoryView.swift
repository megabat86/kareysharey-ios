import SwiftUI

struct FactoryView: View {
    var body: some View {
        Screen("Factory") {
            ScrollView {
                VStack(spacing: 10) {
                    SampleBanner()
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("The photo archive")
                                .font(.headline)
                                .foregroundStyle(Theme.ink)
                            Text("Browse, Memories, Map and Wall will open here, with the daily mystery box and a photo agent you can ask anything.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                    }
                }
                .padding(16)
            }
        }
    }
}
