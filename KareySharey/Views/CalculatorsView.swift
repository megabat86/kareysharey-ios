import SwiftUI

struct CalculatorsView: View {
    var body: some View {
        Screen("Calculators") {
            ScrollView {
                VStack(spacing: 10) {
                    SampleBanner()
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("I'm Hungie")
                                .font(.headline)
                                .foregroundStyle(Theme.ink)
                            Text("The feeding planner: foods, supplements and treats against a daily calorie target.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Dog vs. Chocolate")
                                .font(.headline)
                                .foregroundStyle(Theme.ink)
                            Text("The toxicity calculator: what was eaten, how much, and what to do next.")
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
