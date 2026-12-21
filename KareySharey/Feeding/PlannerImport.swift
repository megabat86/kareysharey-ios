import Foundation

/// The public planner is untrusted. Read a small projection of its visible fields
/// on request. It cannot supply identifiers, reminder times or an enabled flag.
struct PlannerImport: Decodable {
    private struct Row: Decodable {
        let name: String
        let grams: Double
        let kcal: Double
        let gramsPerCup: Double?
    }

    private let targetKcal: Double
    private let extrasKcal: Double
    private let foods: [Row]

    static func menu(from json: String) -> FeedingMenu? {
        guard json.utf8.count <= 32_768,
              let rows = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              (1...40).contains(rows.foods.count) else { return nil }
        let menu = FeedingMenu(targetKcal: rows.targetKcal, foods: rows.foods.map {
            FeedingFood(name: $0.name, amount: $0.grams, unit: "g",
                        kcal: $0.kcal, gramsPerCup: $0.gramsPerCup)
        }, extrasKcal: rows.extrasKcal)
        return menu.isValid ? menu : nil
    }

    // Keep the markers private to WebKit's isolated client world. The public page
    // starts with sample data. A recommendation must never inherit those defaults.
    static let watchEdits = #"""
    document.ksEdits = new Set();
    document.addEventListener("input", event => {
        if (event.isTrusted && event.target.id) document.ksEdits.add(event.target.id);
    }, true);
    """#

    static let readProfile = #"""
    const field = id => document.ksEdits?.has(id) ? document.getElementById(id)?.value : null;
    const weight = Number(field("weight")), unit = document.querySelector("#weightUnit")?.value;
    const age = field("age");
    return JSON.stringify({
        species: field("species"), status: field("status"), activity: field("activity"),
        breed: field("breed")?.trim().slice(0,80), bcs: Number(field("bcs")) || null,
        ageYears: age ? Number(age) : null,
        weightKG: weight > 0 && ["kg", "lb"].includes(unit)
            ? weight * (unit === "lb" ? 0.45359237 : 1) : null
    });
    """#

    // I'm Hungie 0.3 shows localized, rounded kcal. Import those exact totals,
    // not a second calculation from separately rounded grams and kcal/kg.
    static let readMenu = #"""
    const cards = [...document.querySelectorAll("#foodRows .food-card")];
    const totals = [...document.querySelectorAll("#wholeDayTable .whole-row:not(.head)")];
    const extras = document.querySelectorAll("#extraRows .extra-row");
    if (!cards.length || cards.length > 40 || totals.length !== cards.length + extras.length)
        throw Error("Incomplete food table");
    const formatter = new Intl.NumberFormat();
    const parts = formatter.formatToParts(12345.6);
    const group = parts.find(p => p.type === "group")?.value;
    const decimal = parts.find(p => p.type === "decimal").value;
    function calories(element) {
        let text = element.textContent.trim();
        if (!text.endsWith(" kcal")) throw Error("Missing calories");
        text = text.slice(0, -5);
        if (group) text = text.replaceAll(group, "");
        text = text.replace(decimal, ".");
        for (let i = 0; i < 10; i++) text = text.replaceAll(formatter.format(i), String(i));
        if (!/^\d+(\.\d+)?$/.test(text)) throw Error("Invalid calories");
        return Number(text);
    }
    const foods = cards.map((card, i) => {
        const name = card.querySelector(".food-name input").value.trim();
        const density = card.querySelector('[data-k="gramsCup"]');
        if (name !== totals[i].firstElementChild.textContent.trim() || name.length > 120)
            throw Error("Review food names");
        return {name, grams: card.querySelector('[data-k="grams"]').valueAsNumber,
                gramsPerCup: density.value === "" ? null : density.valueAsNumber,
                kcal: calories(totals[i].lastElementChild)};
    });
    return JSON.stringify({foods, targetKcal: document.querySelector("#targetKcal").valueAsNumber,
                           extrasKcal: calories(document.querySelector("#extrasTotal"))});
    """#

    static let setTarget = #"""
    const field = document.querySelector("#targetKcal");
    if (!field || !Number.isFinite(target) || target < 50 || target > 10000) return false;
    field.valueAsNumber = target;
    field.dispatchEvent(new Event("input", {bubbles: true}));
    return field.valueAsNumber === target;
    """#
}
