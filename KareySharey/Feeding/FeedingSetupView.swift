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
    private let hadFoods: Bool
    @State private var perMeal: Bool
    @State private var grams: String
    @State private var calories: String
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
        hadFoods = !initial.foods.isEmpty
        _perMeal = State(initialValue: initial.isSimple || initial.foods.isEmpty)
        _grams = State(initialValue: initial.simple?.grams.map(FeedingFoodDraft.display) ?? "")
        _calories = State(initialValue: initial.simple?.kcal.map(FeedingFoodDraft.display) ?? "")
        _target = State(initialValue: initial.targetKcal > 0 ? FeedingFoodDraft.display(initial.targetKcal) : "")
        _extras = State(initialValue: initial.extrasKcal > 0 ? FeedingFoodDraft.display(initial.extrasKcal) : "")
        _foods = State(initialValue: initial.foods.isEmpty ? [FeedingFoodDraft()] :
                       initial.foods.map { FeedingFoodDraft($0) })
    }

    private var simplePortion: FeedingMenu.SimplePortion? {
        guard let portion = FeedingMenu.SimplePortion.draft(grams: grams, calories: calories),
              portion.isValid(meals: minutes.count) else { return nil }
        return portion
    }

    private var menu: FeedingMenu? {
        guard let interval = Int(snooze) else { return nil }
        var plan: FeedingMenu
        if perMeal {
            guard let simplePortion else { return nil }
            plan = FeedingMenu(simple: simplePortion)
        } else {
            guard let targetKcal = FeedingFoodDraft.number(target),
                  let extrasKcal = extras.isEmpty ? 0 : FeedingFoodDraft.number(extras) else { return nil }
            plan = FeedingMenu(targetKcal: targetKcal, foods: foods.compactMap(\.food), extrasKcal: extrasKcal)
            guard plan.foods.count == foods.count else { return nil }
        }
        plan.minutes = minutes.sorted()
        plan.enabled = enabled
        plan.snoozeMinutes = interval
        return plan.isValid ? plan : nil
    }

    var body: some View {
        Form {
            schedule
            Section {
                Picker("Portions", selection: $perMeal) {
                    Text("Per meal").tag(true)
                    Text("Daily foods").tag(false)
                }
                .pickerStyle(.segmented)
                if perMeal {
                    numberField("Grams", text: $grams, placeholder: "Optional")
                    numberField("Calories (kcal)", text: $calories, placeholder: "Optional")
                    if simplePortion == nil {
                        Text("Use positive numbers and keep daily calories at or below 10,000 kcal.")
                            .font(.footnote).foregroundStyle(Theme.alert)
                    }
                }
            } header: {
                Text("Portions")
            } footer: {
                if perMeal {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Enter grams, calories or both for each meal. Leave both blank for a schedule only.")
                        if hadFoods {
                            Text("Saving here replaces the daily food list and calorie budget.").foregroundStyle(Theme.alert)
                        }
                    }
                }
            }
            if !perMeal {
                if let menu { portions(menu) }
                dailyFoods
            }
            if let menu, menu.enabled { MealSnoozes(draft: menu) }
        }
        .disabled(saving)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Meal plan")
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

    @ViewBuilder
    private var dailyFoods: some View {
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
            numberField("Follow-up, minutes", text: $snooze, keyboard: .numberPad)
            if !(1...1440).contains(Int(snooze) ?? 0) {
                Text("Enter 1 to 1,440 whole minutes.").foregroundStyle(Theme.alert)
            }
        } header: {
            Label(petName, systemImage: "pawprint.fill")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Meal alerts show your pet’s name, the scheduled time and any planned amounts. Each unlogged meal gets one follow-up. Snoozing restarts that interval.")
                Text("Saving adds the plan to KareySharey Records, visible to anyone with this pet’s public link. Signing out pauses alerts.")
            }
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
