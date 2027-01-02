import SwiftUI
import CryptoKit

/// Creating a medication never records an administration. A start time is sent only for a schedule.
@MainActor
struct AddMedication: View {
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var pet: Pet?
    @State private var name = ""
    @State private var strength = ""
    @State private var presentation = ""
    @State private var usual = DoseDraft(nil)
    @State private var scheduled = true
    @State private var frequency = ""
    @State private var firstDue = Date()
    @State private var saving = false
    @State private var message: String?
    // Reuse this operation ID even after a lost response or a failed refresh.
    @State private var key = UUID().uuidString

    private var hours: Double? {
        guard scheduled, let value = DoseDraft.number(frequency) else { return nil }
        let total = value * 60
        guard (1...120_000).contains(total.rounded()), abs(total.rounded() - total) < 0.000001 else { return nil }
        return total.rounded() / 60
    }

    private func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var issue: String? {
        for (label, text, size) in [("Name", name, 80), ("Strength", strength, 40), ("Form", presentation, 40)] {
            if text.rangeOfCharacter(from: .controlCharacters) != nil || clean(text).utf16.count > size {
                return "\(label) must be one line, up to \(size) characters."
            }
        }
        return nil
    }

    private var canSave: Bool {
        pet != nil && pet?.id == store.snapshot?.pet.id && !saving && !store.stale && !store.syncing &&
            !clean(name).isEmpty && issue == nil && usual.details != nil &&
            (!scheduled || hours != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Medication name", text: $name)
                        .textInputAutocapitalization(.words).autocorrectionDisabled()
                    TextField("Product strength (optional)", text: $strength)
                        .autocorrectionDisabled()
                    if let issue { Text(issue).foregroundStyle(DoseTheme.amber).font(.footnote) }
                } header: {
                    Label(pet?.name ?? "Medication", systemImage: "pawprint.fill")
                }
                schedule
                Section {
                    DisclosureGroup("Form & usual dose") {
                        TextField("Form, such as tablet", text: $presentation)
                        DoseFields(draft: $usual, usual: true, amounts: [])
                    }
                }
                if let message {
                    Section { Text(message).foregroundStyle(DoseTheme.amber) }
                }
                if store.stale {
                    Section {
                        Text("Connect and refresh before adding a medication.")
                        Button("Refresh") { Task { await store.refresh() } }.disabled(store.syncing)
                    }
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add medication")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Adding…" : "Add") { save() }.disabled(!canSave)
                }
            }
            .onAppear { if pet == nil { pet = store.snapshot?.pet } }
        }
        .interactiveDismissDisabled(saving)
        .tint(DoseTheme.teal)
    }

    private var schedule: some View {
        Section {
            if scheduled {
                HStack {
                    Text("Every")
                    TextField("Hours", text: $frequency)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .accessibilityLabel("Hours between doses")
                    Text("hours")
                }
                DatePicker("Start time", selection: $firstDue, displayedComponents: .hourAndMinute)
            }
            Toggle("As needed", isOn: Binding(get: { !scheduled }, set: { scheduled = !$0 }))
        }
    }

    private func save() {
        guard canSave, let details = usual.details else { return }
        let interval = hours
        let clock = interval.flatMap { PrescriptionInventory.clock(firstDue, hours: $0) }
        let first = clock?.next
        guard !scheduled || first != nil else { return }
        message = nil
        saving = true
        Task { @MainActor in
            let feedback = await store.addMedication(name: clean(name), strength: clean(strength),
                presentation: clean(presentation), hours: interval, firstDue: first, usual: details, key: key, start: clock?.start)
            saving = false
            if let feedback { message = feedback } else { dismiss() }
        }
    }
}

/// Only the picker changes. Editing a short label never rewrites a medication or a saved dose.
private struct UnitChoices: Codable {
    static let standard = ["mL", "mg", "cap", "tab", "tsp", "g", "kcal", "mcg", "drop", "unit"]
    var added: [String] = []
    var hidden: [String] = []

    static func load(_ data: Data) -> UnitChoices {
        (try? JSONDecoder().decode(UnitChoices.self, from: data)) ?? UnitChoices()
    }

    static func label(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 16,
              input.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text == "ml" ? "mL" : text
    }

    func custom(_ remote: [String]) -> [String] {
        var used = Set(Self.standard + hidden)
        return (remote + added).compactMap(Self.label).filter { used.insert($0).inserted }
    }

    mutating func remove(_ unit: String, remote: [String]) {
        added.removeAll { $0 == unit }
        if remote.compactMap(Self.label).contains(unit), !hidden.contains(unit) { hidden.append(unit) }
    }

    mutating func insert(_ unit: String, remote: [String]) {
        hidden.removeAll { $0 == unit }
        if !remote.compactMap(Self.label).contains(unit), !added.contains(unit) { added.append(unit) }
    }
}

@MainActor
struct DoseUnitMenu: View {
    @Binding var value: String
    @EnvironmentObject private var store: DoseStore

    var body: some View {
        if let snapshot = store.snapshot {
            PetUnitPicker(value: $value, pet: snapshot.pet, remote: snapshot.units ?? [])
                .id(snapshot.pet.id)
        }
    }
}

private struct PetUnitPicker: View {
    @Binding var value: String
    let pet: Pet
    let remote: [String]
    @AppStorage private var stored: Data
    @State private var managing = false

    init(value: Binding<String>, pet: Pet, remote: [String]) {
        self._value = value
        self.pet = pet
        self.remote = remote
        let scope = SHA256.hash(data: Data(pet.id.utf8)).map { String(format: "%02x", $0) }.joined()
        _stored = AppStorage(wrappedValue: Data(), "ks.doseUnits." + scope)
    }

    var body: some View {
        Menu {
            ForEach(UnitChoices.standard + UnitChoices.load(stored).custom(remote), id: \.self) { unit in
                Button { value = unit } label: {
                    if unit == value { Label(unit, systemImage: "checkmark") } else { Text(unit) }
                }
            }
            Divider()
            Button { managing = true } label: { Label("Add or edit units", systemImage: "slider.horizontal.3") }
            Button("Clear unit") { value = "" }
        } label: {
            Image(systemName: "chevron.down.circle").font(.title3)
                .foregroundStyle(DoseTheme.teal).frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Choose or edit a unit")
        .accessibilityValue(value)
        .sheet(isPresented: $managing) {
            UnitManager(pet: pet, remote: remote, stored: $stored, value: $value)
        }
    }
}

private struct UnitManager: View {
    let pet: Pet
    let remote: [String]
    @Binding var stored: Data
    @Binding var value: String
    @Environment(\.dismiss) private var dismiss
    @State private var editing: String?
    @State private var text = ""

    private var choices: UnitChoices { UnitChoices.load(stored) }
    private var custom: [String] { choices.custom(remote) }
    private func save(_ updated: UnitChoices) {
        if let data = try? JSONEncoder().encode(updated) { stored = data }
    }

    private var available: String? {
        guard let label = UnitChoices.label(text), !UnitChoices.standard.contains(label),
              !custom.contains(label) else { return nil }
        return label
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Unit label", text: $text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !text.isEmpty && available == nil {
                        Text("Use a new label of 1 to 16 characters.").font(.footnote).foregroundStyle(DoseTheme.amber)
                    }
                    Button(editing == nil ? "Add and use" : "Save label") { submit() }
                        .disabled(available == nil)
                    if editing != nil { Button("Cancel edit") { editing = nil; text = "" } }
                } header: {
                    Text(editing.map { "Rename \($0)" } ?? "New unit")
                } footer: {
                    Text("These choices are saved for \(pet.name) on this iPhone. Earlier entries keep their original units.")
                }
                if !custom.isEmpty {
                    Section("Custom units") {
                        ForEach(custom, id: \.self) { unit in
                            HStack {
                                Text(unit)
                                Spacer()
                                Button { editing = unit; text = unit } label: {
                                    Image(systemName: "pencil").frame(width: 44, height: 44)
                                }.accessibilityLabel("Rename \(unit)")
                                Button(role: .destructive) {
                                    var updated = choices
                                    updated.remove(unit, remote: remote)
                                    save(updated)
                                    if editing == unit { editing = nil; text = "" }
                                } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }.accessibilityLabel("Remove \(unit)")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("Dose units")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(DoseTheme.teal)
    }

    private func submit() {
        guard let unit = available else { return }
        var updated = choices
        if let editing { updated.remove(editing, remote: remote) }
        updated.insert(unit, remote: remote)
        save(updated)
        if editing == nil { value = unit; dismiss() }
        editing = nil
        text = ""
    }
}
