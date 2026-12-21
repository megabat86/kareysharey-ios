import SwiftUI
import UIKit

/// Edits a local copy. Only Save can change the selected pet's reminders.
@MainActor
struct FeedingSetupView: View {
    let petName: String
    let onSave: (FeedingMenu) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var enabled: Bool
    @State private var minutes: [Int]
    @State private var snooze: String
    @State private var target: String
    @State private var extras: String
    @State private var foods: [FeedingFoodDraft]
    @State private var saving = false
    @State private var error: String?

    init(petName: String, initial: FeedingMenu, onSave: @escaping (FeedingMenu) async -> String?) {
        self.petName = petName
        self.onSave = onSave
        _enabled = State(initialValue: initial.enabled)
        _minutes = State(initialValue: initial.minutes)
        _snooze = State(initialValue: String(initial.snoozeMinutes))
        _target = State(initialValue: initial.targetKcal > 0 ? FeedingFoodDraft.display(initial.targetKcal) : "")
        _extras = State(initialValue: initial.extrasKcal > 0 ? FeedingFoodDraft.display(initial.extrasKcal) : "")
        _foods = State(initialValue: initial.foods.isEmpty ? [FeedingFoodDraft()] :
                       initial.foods.map { FeedingFoodDraft($0) })
    }

    private var menu: FeedingMenu? {
        guard let targetKcal = FeedingFoodDraft.number(target),
              let extrasKcal = extras.isEmpty ? 0 : FeedingFoodDraft.number(extras),
              let interval = Int(snooze) else { return nil }
        var plan = FeedingMenu(targetKcal: targetKcal, foods: foods.compactMap(\.food), extrasKcal: extrasKcal)
        plan.minutes = minutes.sorted()
        plan.enabled = enabled
        plan.snoozeMinutes = interval
        return plan.foods.count == foods.count && plan.isValid ? plan : nil
    }

    var body: some View {
        Form {
            if let menu {
                portions(menu)
                if menu.enabled { MealSnoozes(draft: menu) }
            }
            schedule
            Section {
                numberField("Target, kcal/day", text: $target)
                NavigationLink {
                    EnergyGuideView { target = FeedingFoodDraft.display($0) }
                } label: {
                    Label("Estimate daily calories", systemImage: "function")
                }
                numberField("Extras, kcal/day", text: $extras, placeholder: "0")
            } header: {
                Text("Daily budget")
            } footer: {
                Text("The target includes treats, supplements and other extras. Changing it leaves food portions alone.")
            }
            ForEach($foods) { $food in
                FoodFields(food: $food, removable: foods.count > 1) {
                    let id = food.id
                    foods.removeAll { $0.id == id }
                }
            }
            if foods.count < 40 {
                Button { foods.append(FeedingFoodDraft()) } label: {
                    Label("Add food", systemImage: "plus.circle")
                }
            }
            if menu == nil {
                Text("Enter a daily target of 50–10,000 kcal, complete each food and choose distinct meal times. Daily totals can be up to 10,000 kcal.")
                    .font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .disabled(saving)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Feeding")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save") {
                    guard let plan = menu, !saving else { return }
                    saving = true
                    Task {
                        error = await onSave(plan)
                        saving = false
                        if error == nil { dismiss() }
                    }
                }
                .disabled(saving || menu == nil)
            }
        }
        .interactiveDismissDisabled(saving)
        .alert("Couldn’t save this plan", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("OK") { error = nil } } message: { Text(error ?? "") }
    }

    private func portions(_ plan: FeedingMenu) -> some View {
        Section {
            ForEach(plan.portions) { portion in
                VStack(alignment: .leading, spacing: 4) {
                    Text(portion.name).font(.headline)
                    Text("\(portion.amount.formatted(.number.precision(.significantDigits(1...5)))) \(portion.unit) · \(kcal(portion.kcal))")
                }
            }
            LabeledContent("Per meal", value: kcal(plan.foodKcal / Double(plan.minutes.count)))
            LabeledContent("Day with extras", value: kcal(plan.totalKcal))
            let difference = plan.totalKcal - plan.targetKcal
            if abs(difference) >= 0.1 {
                Text("\(kcal(abs(difference))) \(difference > 0 ? "over" : "under") the daily target")
                    .foregroundStyle(Theme.alert)
            }
        } header: {
            Text("\(petName) · Each meal · \(plan.minutes.count) per day")
        } footer: {
            Text("Daily foods are divided equally. Extras are counted once for the day and served separately.")
        }
    }

    private func kcal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " kcal"
    }

    private var schedule: some View {
        Section {
            Toggle("Meal reminders", isOn: $enabled)
            Picker("Meals per day", selection: Binding(get: { minutes.count }, set: resize)) {
                ForEach(1...4, id: \.self) { count in Text("\(count)").tag(count) }
            }.pickerStyle(.segmented)
            ForEach(minutes.indices, id: \.self) { index in
                DatePicker("Meal \(index + 1)", selection: time(index), displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
            }
            if Set(minutes).count != minutes.count {
                Text("Choose a different time for each meal.").foregroundStyle(Theme.alert)
            }
            numberField("Snooze, minutes", text: $snooze, keyboard: .numberPad)
            if !(1...1440).contains(Int(snooze) ?? 0) {
                Text("Enter 1 to 1,440 whole minutes.").foregroundStyle(Theme.alert)
            }
        } header: {
            Label(petName, systemImage: "pawprint.fill")
        } footer: {
            Text("One alert per meal at local time each day, with one optional snooze. This iPhone keeps your plan. Signing out clears it.")
        }
    }

    private func resize(_ count: Int) {
        if minutes.count > count { minutes = Array(minutes.prefix(count)) }
        for time in [480, 1080, 780, 1260] where minutes.count < count && !minutes.contains(time) {
            minutes.append(time)
        }
        minutes.sort()
    }

    /// The picker edits a wall-clock time, independent of today's daylight saving transition.
    private func time(_ index: Int) -> Binding<Date> {
        Binding(get: {
            let minute = minutes.indices.contains(index) ? minutes[index] : 0
            return Date(timeIntervalSinceReferenceDate: Double(minute * 60))
        }, set: { date in
            guard minutes.indices.contains(index) else { return }
            let parts = Calendar.current.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: date)
            minutes[index] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        })
    }
}

@MainActor
private struct FoodFields: View {
    @Binding var food: FeedingFoodDraft
    let removable: Bool
    let remove: () -> Void

    private var rateUnit: String {
        switch food.unit {
        case "": return "unit"
        case "cups": return "cup"
        case "g": return "gram"
        default: return food.unit
        }
    }

    var body: some View {
        Section {
            TextField("Food name", text: $food.name).autocorrectionDisabled()
            Picker("Measure", selection: Binding(
                get: { food.custom ? "" : food.unit },
                set: { food.changeUnit(to: $0) }
            )) {
                Text("Grams").tag("g")
                Text("US cups").tag("cups")
                Text("Tbsp").tag("tbsp")
                Text("Add your own").tag("")
            }
            if food.custom {
                TextField("Unit, e.g. scoop", text: $food.unit)
                    .textInputAutocapitalization(.never)
            }
            numberField("Amount per day", text: $food.amount)
            numberField("kcal per \(rateUnit)", text: $food.kcalPerUnit)
            if !food.custom {
                numberField("Grams per cup", text: $food.gramsPerCup, placeholder: "Optional")
            }
            if removable {
                Button("Remove food", role: .destructive, action: remove)
            }
        } header: {
            Text("Daily food")
        } footer: {
            Text("Check calories and grams per cup on the package. Planner values can be estimates. A US cup is 16 tbsp. Enter grams per cup to convert to weight. Without a conversion, switching units clears the quantities.")
        }
    }
}

@MainActor
private func numberField(_ label: String, text: Binding<String>, placeholder: String = "Required",
                         keyboard: UIKeyboardType = .decimalPad) -> some View {
    LabeledContent(label) {
        TextField(placeholder, text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.trailing)
            .accessibilityLabel(label)
    }
}
