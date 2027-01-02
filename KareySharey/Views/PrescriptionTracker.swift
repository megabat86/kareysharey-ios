import SwiftUI
import UIKit

@MainActor
struct PrescriptionTracker: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var inventory: PrescriptionInventory?
    @State private var issue: String?
    @State private var retry = 0
    @State private var search = ""
    @State private var filter = FormFilter.all
    var selectedID: String? = nil

    private enum FormFilter: String, CaseIterable {
        case all = "All", tab = "Tablets", cap = "Capsules", liquid = "Liquids"
        func accepts(_ unit: String) -> Bool {
            switch self {
            case .all: return true
            case .cap: return unit == "cap"
            case .tab: return unit == "tab"
            case .liquid: return unit == "mL"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if session.locked { ProgressView() }
                else if let inventory {
                    if let id = selectedID {
                        if let item = inventory.items.first(where: { $0.id == id }) {
                            InventoryEditor(inventory: inventory, item: item, finish: { dismiss() })
                        } else {
                            ContentUnavailableView("Prescription unavailable", systemImage: "pills",
                                                   description: Text("Refresh Upcoming to check this medication."))
                        }
                    } else { list(inventory) }
                } else if let issue {
                    ContentUnavailableView {
                        Label("Medications unavailable", systemImage: "pills")
                    } description: { Text(issue) } actions: { Button("Retry") { retry += 1 } }
                } else { ProgressView("Loading medications…") }
            }
            .navigationTitle(selectedID == nil ? "Medications" : "Edit medication")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(selectedID == nil ? "Done" : "Cancel") { dismiss() }
                }
            }
            .task(id: retry) {
                guard let token = session.token, !session.locked else { return }
                issue = nil
                do {
                    let result = try await InventoryClient().read(token: token)
                    guard session.token == token, !Task.isCancelled else { return }
                    inventory = result
                } catch { issue = error.localizedDescription }
            }
            .onChange(of: session.token) { _, _ in dismiss() }
            .onChange(of: session.locked) { _, locked in if locked { dismiss() } }
        }
        .tint(Theme.blue)
    }

    private func list(_ inventory: PrescriptionInventory) -> some View {
        let items = inventory.items.filter {
            filter.accepts($0.unit) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
        return List {
            Section {
                Picker("Form", selection: $filter) {
                    ForEach(FormFilter.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.pickerStyle(.segmented)
            } header: { Text(inventory.petName) }
            if items.isEmpty { Text("No matching home medications.").foregroundStyle(Theme.sub) }
            ForEach(items) { item in
                NavigationLink {
                    InventoryEditor(inventory: inventory, item: item, finish: { dismiss() })
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.name).font(.headline)
                        Text([item.strength, item.form].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Theme.sub)
                        if let count = item.onHand {
                            Text("\(DoseDraft.display(count)) \(item.unit) on hand · \(item.refills.map { String($0) } ?? "—") refills")
                                .font(.subheadline.weight(.medium))
                        }
                        if item.stopped { Text("Inactive · Review to resume").foregroundStyle(Theme.sub) }
                        else if item.archived { Text("Archived in Doses").foregroundStyle(Theme.alert) }
                        if item.needsCheck { Text("Check count").foregroundStyle(Theme.alert) }
                    }
                }
            }
        }.searchable(text: $search, prompt: "Find medication")
            .scrollContentBackground(.hidden).background(Theme.ground)
    }
}

@MainActor
private struct InventoryEditor: View {
    let inventory: PrescriptionInventory
    let item: PrescriptionInventory.Item
    let finish: () -> Void
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: DoseStore
    @State private var strength: String
    @State private var form: String
    @State private var per: String
    @State private var stock: String
    @State private var refills: String
    @State private var restore = false
    @State private var clockChanged = false
    @State private var start: Date
    @State private var scheduled: Bool
    @State private var hours: String
    @State private var saving = false
    @State private var issue: String?

    init(inventory: PrescriptionInventory, item: PrescriptionInventory.Item, finish: @escaping () -> Void) {
        self.inventory = inventory
        self.item = item
        self.finish = finish
        _strength = State(initialValue: item.strength)
        _form = State(initialValue: item.form)
        _per = State(initialValue: DoseDraft.display(item.perDose))
        _stock = State(initialValue: DoseDraft.display(item.onHand))
        _refills = State(initialValue: item.refills.map { String($0) } ?? "")
        _hours = State(initialValue: DoseDraft.display(item.hours))
        _start = State(initialValue: item.first ?? item.lastDose ?? Date())
        _scheduled = State(initialValue: !item.asNeeded)
    }

    private var unit: String { PrescriptionInventory.unit(form) }
    private var amount: Double? {
        if stock == "0" || stock == "0.0" || stock == "0,0" { return 0 }
        return DoseDraft.number(stock)
    }
    private var choices: [String] {
        let standard = ["Tablet","Capsule","Chewable","Liquid / suspension","Topical","Paste","Powder","Other"]
        return standard.contains(item.form) ? standard : [item.form] + standard
    }

    var body: some View {
        Form {
            Section {
                Text(item.name).font(.title3.bold())
                field("Strength", text: $strength, keyboard: .default)
                if item.stopped { Toggle("Resume tracking", isOn: $restore) }
                else if item.archived { Toggle("Restore in Doses", isOn: $restore) }
                if !item.stopped || restore {
                    if scheduled {
                        HStack {
                            Text("Every")
                            TextField("Hours", text: $hours).keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing).accessibilityLabel("Hours between doses")
                            Text("hours")
                        }
                        DatePicker("Start time", selection: $start, displayedComponents: .hourAndMinute)
                            .onChange(of: start) { _, _ in clockChanged = true }
                    } else {
                        Button("Set a schedule") { scheduled = true; clockChanged = true }
                    }
                }
            } header: { Text(inventory.petName) }
            Section {
                Picker("Form", selection: $form) {
                    ForEach(choices, id: \.self) { Text($0.isEmpty ? "Unit" : $0).tag($0) }
                }
                field("\(unit) per dose", text: $per)
                if let usual = item.usual, !usual.summary.isEmpty {
                    Text("Saved dose · \(usual.summary)").font(.footnote).foregroundStyle(Theme.sub)
                }
                field("\(unit) on hand", text: $stock)
                field("Refills left", text: $refills, keyboard: .numberPad)
                if let n = amount, let p = DoseDraft.number(per), n / p < 1e9 {
                    Text("\(Int(floor(n / p + 1e-9))) full doses left").foregroundStyle(Theme.sub)
                }
                if item.needsCheck { Text("Confirm the physical count.").foregroundStyle(Theme.alert) }
            } header: { Text("Inventory") }
            if let issue { Text(issue).foregroundStyle(Theme.alert) }
        }
        .disabled(saving)
        .scrollContentBackground(.hidden).background(Theme.ground)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Edit medication")
        .interactiveDismissDisabled(saving)
        .safeAreaInset(edge: .bottom) {
            Button { Task { await save() } } label: {
                Text(saving ? "Saving…" : "Save").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Theme.onYellow).background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
            }.disabled(saving).padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
        }
    }

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType = .decimalPad) -> some View {
        LabeledContent(label) {
            TextField("—", text: text).keyboardType(keyboard).multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
        }
    }

    private func save() async {
        guard !saving, let token = session.token, !session.locked else { return }
        guard store.pending[item.id] == nil, !store.failed.contains(item.id) else {
            issue = "Sync the pending entry for this medication first."; return
        }
        let reschedule = scheduled && (!item.stopped || restore) &&
            (restore || clockChanged || DoseDraft.number(hours) != item.hours)
        guard let p = DoseDraft.number(per), stock.isEmpty ? item.onHand == nil : amount != nil,
              refills.isEmpty || (Int(refills) ?? -1) >= 0 else {
            issue = "Check units per dose, the physical count and whole refills."; return
        }
        let clock = DoseDraft.number(hours).flatMap { PrescriptionInventory.clock(start, hours: $0) }
        guard (!item.missing || restore) && (!reschedule || clock != nil) else {
            issue = "Check the interval and start time."; return
        }
        let change = PrescriptionInventory.Change(strength: strength.trimmingCharacters(in: .whitespaces),
            form: form, perDose: p, onHand: amount, refills: Int(refills), restore: restore,
            next: reschedule ? clock?.next : nil, hours: DoseDraft.number(hours), start: clock?.start)
        saving = true
        defer { saving = false }
        do {
            try await InventoryClient().save(inventory, id: item.id, change: change, token: token)
            guard session.token == token, !session.locked else { return }
            await store.refresh()
            finish()
        } catch KareyAPIError.rejected(409) {
            issue = "The prescription changed elsewhere. Reopen it to review the latest count."
        } catch { issue = error.localizedDescription }
    }
}
