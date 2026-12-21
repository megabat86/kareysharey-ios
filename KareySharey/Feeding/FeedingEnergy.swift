import Foundation

/// Local estimates for healthy dogs and cats. All weights inside the model are kilograms.
/// FEDIAF Nutritional Guidelines (September 2025), pp. 53–57, Tables VII-6 through VII-10.
/// Merck Veterinary Manual, Daily Maintenance Energy Requirements for Dogs and Cats.
/// Age, activity, breed and reproductive estimates are alternatives. Never stack factors.
struct FeedingEnergy {
    enum Species: String, CaseIterable { case dog = "Dog", cat = "Cat" }
    enum Stage: String, CaseIterable {
        case growing = "Growing, weaned"
        case fixed = "Adult, spayed or neutered"
        case intact = "Adult, intact"
        case pregnant = "Pregnant"
        case nursing = "Nursing"

        var adult: Bool { self == .fixed || self == .intact }
    }

    enum Activity: String, CaseIterable {
        case unknown = "Unsure"
        case low = "Under 1 hr/day"
        case moderate = "1–3 hr/day, gentle"
        case vigorous = "1–3 hr/day, vigorous"
        case working = "3–6 hr/day, working"
        case extreme = "Endurance or extreme work"
    }

    enum WeightUnit: String, CaseIterable {
        case lb, kg
        func kilograms(_ weight: Double) -> Double { self == .lb ? weight * 0.45359237 : weight }
    }

    struct Estimate {
        let kcal: Double
        let basis: String
        var range: ClosedRange<Double>?
        var references: [String] = []
        var note: String = ""

        // Match the owner feeding plan bounds. Show outlying results without clamping them.
        var target: Double? { (50...10_000).contains(kcal) ? kcal.rounded() : nil }
    }

    enum Result {
        case estimate(Estimate)
        case guidance(String)
    }

    var species: Species
    var stage: Stage
    var kg: Double
    var ageMonths: Double
    var breed = ""
    var activity = Activity.unknown
    var indoorCat = false
    var matureKg: Double?
    var week: Int?
    var litter: Int?
    var needsIndividualPlan = false

    func calculate() -> Result {
        if needsIndividualPlan {
            return .guidance("Ask your vet for a daily target for illness, a therapeutic diet or a weight change. You can enter that target in the feeding plan.")
        }
        guard kg.isFinite, kg > 0, kg <= (species == .dog ? 150 : 30) else {
            return .guidance("Check the current weight and its unit. This guide supports dogs up to 150 kg and cats up to 30 kg.")
        }
        guard ageMonths.isFinite, ageMonths > 0 else { return .guidance("Enter the pet’s age.") }
        if stage == .growing {
            guard ageMonths >= 8 * 12.0 / 52, ageMonths < 12 else {
                return .guidance("This growth estimate covers weaned pets from 8 weeks to under 1 year. For younger pets or continued growth after a year, ask your vet for a target.")
            }
        } else if ageMonths < 12 {
            return .guidance("Adult estimates start at one year. Choose growth for a weaned youngster or ask your vet about early reproduction.")
        }
        return species == .dog ? dog() : cat()
    }

    private func dog() -> Result {
        let metabolic = pow(kg, 0.75)
        switch stage {
        case .growing:
            // Merck's age-only factors are a fallback when expected adult size is unknown.
            guard let matureKg else {
                let factor = ageMonths < 4 ? 3.0 : 2.0
                return .estimate(Estimate(kcal: factor * 70 * metabolic,
                    basis: "Rough puppy estimate · age and weight only",
                    note: "Merck uses \(Int(factor)) times resting energy for this growth stage. Enter the expected adult weight to account for breed size. Review the growth curve with your vet."))
            }
            guard matureKg.isFinite, matureKg >= kg, matureKg <= 150 else {
                return .guidance("Enter the expected healthy adult weight for this puppy’s breed, sex and build. It must be at least the current weight.")
            }
            return .estimate(Estimate(kcal: (254.1 - 135 * kg / matureKg) * metabolic,
                basis: "Puppy growth · current and expected adult size (FEDIAF)",
                note: "Use a complete growth diet. Weigh regularly and review the growth curve with your vet. Recalculate as weight changes."))
        case .pregnant:
            guard let week, (1...9).contains(week) else {
                return .guidance("Enter the week of pregnancy from 1 to 9. Outside that range ask your vet.")
            }
            return .estimate(Estimate(kcal: 132 * metabolic + (week > 4 ? 26 * kg : 0),
                basis: "Pregnancy · week \(week)", note: Self.reproductionNote))
        case .nursing:
            guard let week, (1...4).contains(week), let litter, (1...8).contains(litter) else {
                return .guidance("This estimate covers weeks 1–4 with 1–8 nursing puppies. For other litters or later weeks, ask your vet for a target.")
            }
            let milk = Double(24 * min(4, litter) + 12 * max(0, litter - 4))
            let load = [0.75, 0.95, 1.1, 1.2][week - 1]
            return .estimate(Estimate(kcal: 145 * metabolic + milk * kg * load,
                basis: "Nursing · week \(week) · litter of \(litter)", note: Self.reproductionNote))
        case .fixed, .intact:
            let age = ageMonths < 36 ? 130.0 : (ageMonths <= 84 ? 110.0 : 95.0)
            let factor: Double
            switch activity {
            case .unknown: factor = age
            case .low: factor = 95
            case .moderate: factor = 110
            case .vigorous: factor = 125
            case .working: factor = 150
            case .extreme: return .guidance("Extreme work needs an individual nutrition plan. Ask your vet for a target.")
            }
            var estimate = Estimate(kcal: factor * metabolic,
                basis: activity == .unknown ? "Adult maintenance by age" : "Adult maintenance · \(activity.rawValue)")
            if activity == .working {
                estimate.range = (150 * metabolic)...(175 * metabolic)
                estimate.note = "The starting value uses the low end of the working range."
            }
            if activity != .unknown { estimate.references.append("By age alone · \(Self.whole(age * metabolic)) kcal/day") }
            // The manual's adult factors assume moderate activity, so keep these separate.
            let status = (stage == .fixed ? 1.6 : 1.8) * 70 * metabolic
            estimate.references.append("\(stage.rawValue) · \(Self.whole(status)) kcal/day")
            switch breed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "great dane": estimate.references.append("Great Dane · \(Self.whole(200 * metabolic))–\(Self.whole(250 * metabolic)) kcal/day")
            case "newfoundland": estimate.references.append("Newfoundland · \(Self.whole(80 * metabolic))–\(Self.whole(132 * metabolic)) kcal/day")
            case "husky", "siberian husky": estimate.references.append("Huskies may need less than the general estimate.")
            default: break
            }
            return .estimate(estimate)
        }
    }

    private func cat() -> Result {
        let metabolic = pow(kg, 0.67)
        switch stage {
        case .growing:
            let lower = ageMonths < 4 ? 200.0 : (ageMonths < 9 ? 175.0 : 150.0)
            let upper = ageMonths < 4 ? 250.0 : (ageMonths < 9 ? 200.0 : 150.0)
            return .estimate(Estimate(kcal: (lower + upper) / 2 * metabolic,
                basis: "Kitten growth by age", range: lower == upper ? nil : (lower * metabolic)...(upper * metabolic),
                note: "Use a complete kitten diet and check weight regularly with your vet. The estimate uses the midpoint when a range is shown."))
        case .pregnant:
            return .estimate(Estimate(kcal: 140 * metabolic, basis: "Pregnancy", note: Self.reproductionNote))
        case .nursing:
            guard let week, (1...7).contains(week), let litter, litter > 0 else {
                return .guidance("Enter the number of nursing kittens and week of nursing from 1 to 7. Outside that range ask your vet.")
            }
            let milk = litter < 3 ? 18.0 : (litter <= 4 ? 60.0 : 70.0)
            let load = [0.9, 0.9, 1.2, 1.2, 1.1, 1.0, 0.8][week - 1]
            return .estimate(Estimate(kcal: 100 * metabolic + milk * kg * load,
                basis: "Nursing · week \(week) · litter of \(litter)", note: Self.reproductionNote))
        case .fixed, .intact:
            if indoorCat || stage == .fixed {
                return .estimate(Estimate(kcal: 75 * metabolic, basis: "Indoor or neutered cat",
                    range: (52 * metabolic)...(75 * metabolic),
                    note: "The starting value uses the published average. Use body condition and weight trends to refine it."))
            }
            return .estimate(Estimate(kcal: 100 * metabolic, basis: "Active, intact cat"))
        }
    }

    static func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }
    private static let reproductionNote = "Confirm this estimate with your vet. Nursing needs can change quickly and exceed this figure. Recheck the mother’s condition and the litter’s growth."
}

/// Values the user edited in the calculator, never the page’s sample profile.
struct PlannerProfile: Decodable {
    let species: String?
    let weightKG: Double?
    let ageYears: Double?
    let breed: String?
    let status: String?
    let activity: String?
    let bcs: Int?

    var stage: FeedingEnergy.Stage {
        if let ageYears, ageYears < 1 { return .growing }
        return status == "intact" ? .intact : .fixed
    }

    var effort: FeedingEnergy.Activity {
        switch activity {
        case "low": return .low
        case "typical": return .moderate
        case "active": return .vigorous
        case "working": return .working
        default: return .unknown
        }
    }
}
