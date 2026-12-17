import SwiftUI

struct CalculatorsView: View {
    var body: some View {
        Screen("Calculators") {
            List {
                Link(destination: URL(string: "https://weight.kareysharey.com")!) {
                    Label("I’m Hungie! · Feeding planner", systemImage: "fork.knife")
                }
                Link(destination: URL(string: "https://tox.kareysharey.com")!) {
                    Label("Dog vs. Chocolate · Toxin calculator", systemImage: "function")
                }
            }
            .scrollContentBackground(.hidden)
        }
    }
}
