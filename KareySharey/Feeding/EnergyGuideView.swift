import SwiftUI
import UIKit

/// A draft only. The caller decides how to use the explicitly accepted daily target.
@MainActor
struct EnergyGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var species: FeedingEnergy.Species
    @State private var stage: FeedingEnergy.Stage
    @State private var activity: FeedingEnergy.Activity
    @State private var breed: String
    @State private var weight: String
    @State private var unit: FeedingEnergy.WeightUnit
    @State private var age: String
    @State private var ageUnit: AgeUnit
    @State private var individual: Bool
    @State private var indoorCat: Bool
    @State private var mature = ""
    @State private var week = ""
    @State private var litter = ""
    private let onApply: (Double) -> Void

    private enum AgeUnit: String, CaseIterable {
        case weeks, months, years
        func months(_ value: Double) -> Double {
            switch self {
            case .weeks: return value * 12 / 52
            case .months: return value
            case .years: return value * 12
            }
        }
    }

    init(profile: PlannerProfile? = nil, onApply: @escaping (Double) -> Void) {
        let years = profile?.ageYears
        let growing = profile?.stage == .growing
        _species = State(initialValue: profile?.species == "cat" ? .cat : .dog)
        _stage = State(initialValue: profile?.stage ?? .fixed)
        _breed = State(initialValue: profile?.breed ?? "")
        _weight = State(initialValue: profile?.weightKG.map(Self.display) ?? "")
        _unit = State(initialValue: profile?.weightKG == nil ? .lb : .kg)
        _age = State(initialValue: years.map { Self.display(growing ? $0 * 12 : $0) } ?? "")
        _ageUnit = State(initialValue: growing ? .months : .years)
        _activity = State(initialValue: profile?.effort ?? .unknown)
        _indoorCat = State(initialValue: profile?.effort != .vigorous && profile?.effort != .working)
        _individual = State(initialValue: profile?.bcs.map { !(4...5).contains($0) } ?? false)
        self.onApply = onApply
    }

    private nonisolated static func display(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
    }

    private var result: FeedingEnergy.Result {
        let number = FeedingFoodDraft.number
        return FeedingEnergy(species: species, stage: stage, kg: unit.kilograms(number(weight) ?? 0),
            ageMonths: ageUnit.months(number(age) ?? 0), breed: breed, activity: activity,
            indoorCat: indoorCat, matureKg: mature.isEmpty ? nil : unit.kilograms(number(mature) ?? 0),
            week: Int(week), litter: Int(litter), needsIndividualPlan: individual).calculate()
    }

    var body: some View {
        Form {
            Section {
                Picker("Species", selection: $species) {
                    ForEach(FeedingEnergy.Species.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Life stage", selection: $stage) {
                    ForEach(FeedingEnergy.Stage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                HStack {
                    input("Age", $age)
                    Picker("Age unit", selection: $ageUnit) {
                        ForEach(AgeUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                HStack {
                    input("Weight", $weight)
                    Picker("Weight unit", selection: $unit) {
                        ForEach(FeedingEnergy.WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                TextField("Breed (optional)", text: $breed)
                Toggle("Illness, special diet or weight concern", isOn: $individual)
            } header: {
                Text("Check the profile")
            } footer: {
                Text("Estimates are for healthy pets. A target set by your vet takes priority.")
            }
            if !individual { details }
            Section("Daily energy") {
                switch result {
                case .guidance(let message):
                    Text(message).foregroundStyle(Theme.sub)
                case .estimate(let value):
                    recommendation(value)
                }
            }
            Section("How to read the estimate") {
                Text("Count treats and supplements in the daily total. Check weight and body condition over time and adjust with your vet.")
                Text("For puppies, expected adult size accounts for breed and build. Published adult examples include Great Danes and Newfoundlands. Most breeds have no separate calorie factor.")
                Link("FEDIAF nutritional guidelines · pp. 53–57",
                     destination: URL(string: "https://europeanpetfood.org/wp-content/uploads/2025/09/FEDIAF-Nutritional-Guidelines_2025.pdf#page=53")!)
                Link("Merck Veterinary Manual · daily energy",
                     destination: URL(string: "https://www.merckvetmanual.com/multimedia/table/daily-maintenance-energy-requirements-for-dogs-and-cats")!)
            }.font(.footnote)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Daily calorie guide")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: unit) { old, new in
            func convert(_ text: String) -> String {
                guard let value = FeedingFoodDraft.number(text) else { return "" }
                return Self.display(old.kilograms(value) / new.kilograms(1))
            }
            weight = convert(weight)
            mature = convert(mature)
        }
        .onChange(of: ageUnit) { old, new in
            guard let value = FeedingFoodDraft.number(age) else { age = ""; return }
            age = Self.display(old.months(value) / new.months(1))
        }
        .onChange(of: stage) { _, next in
            if age.isEmpty { ageUnit = next == .growing ? .weeks : .years }
            week = ""
            litter = ""
        }
        .onChange(of: species) { _, _ in
            breed = ""
            weight = ""
            age = ""
            mature = ""
            week = ""
            litter = ""
            activity = .unknown
        }
    }

    @ViewBuilder private var details: some View {
        if stage.adult {
            Section("Activity") {
                if species == .dog {
                    Picker("Typical day", selection: $activity) {
                        ForEach(FeedingEnergy.Activity.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } else {
                    Toggle("Indoor or low activity", isOn: $indoorCat)
                }
            }
        } else if stage == .growing && species == .dog {
            Section {
                input("Expected adult weight (\(unit.rawValue))", $mature)
            } header: {
                Text("Breed and build")
            } footer: {
                Text("Use the expected healthy weight for this breed, sex and build. Leave blank for a rough age-based estimate.")
            }
        } else if stage == .nursing || (stage == .pregnant && species == .dog) {
            Section(stage.rawValue) {
                input("Current week", $week, .numberPad)
                if stage == .nursing {
                    input(species == .dog ? "Puppies nursing" : "Kittens nursing", $litter, .numberPad)
                }
            }
        }
    }

    private func input(_ label: String, _ value: Binding<String>, _ keyboard: UIKeyboardType = .decimalPad) -> some View {
        LabeledContent(label) {
            TextField(label, text: value, prompt: Text("Enter")).keyboardType(keyboard)
                .multilineTextAlignment(.trailing).frame(minWidth: 64)
        }
    }

    @ViewBuilder private func recommendation(_ value: FeedingEnergy.Estimate) -> some View {
        let whole = FeedingEnergy.whole
        Text("About \(whole(value.kcal)) kcal/day").font(.title2.bold())
        Text(value.basis).foregroundStyle(Theme.sub)
        if let range = value.range {
            Text("Reference range · \(whole(range.lowerBound))–\(whole(range.upperBound)) kcal/day")
        }
        if !value.references.isEmpty {
            DisclosureGroup("Compare independent estimates") {
                ForEach(value.references, id: \.self) { Text($0) }
                Text("Each method stands alone. Avoid adding these values together.").font(.footnote)
            }
        }
        if !value.note.isEmpty { Text(value.note).font(.footnote) }
        if let target = value.target {
            Button("Use \(whole(target)) kcal/day") {
                onApply(target)
                dismiss()
            }
            .accessibilityIdentifier("feeding.applyEnergy")
        } else {
            Text("This estimate falls outside the planner’s 50–10,000 kcal/day range. Check the weight and unit with your vet.")
        }
    }
}
