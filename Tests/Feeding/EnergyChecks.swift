// swiftc -swift-version 5 KareySharey/Feeding/FeedingEnergy.swift Tests/Feeding/EnergyChecks.swift -o /tmp/energychecks
import Foundation

@main
struct EnergyChecks {
    static func estimate(_ input: FeedingEnergy) -> FeedingEnergy.Estimate {
        guard case .estimate(let value) = input.calculate() else { fatalError("Expected an estimate") }
        return value
    }

    static func unsupported(_ input: FeedingEnergy) {
        guard case .guidance(let text) = input.calculate(), !text.isEmpty else {
            fatalError("Unsupported inputs must not produce a target")
        }
    }

    static func main() throws {
        // FEDIAF VII-8b. Eight weeks and the expected size of this puppy’s breed.
        var dog = FeedingEnergy(species: .dog, stage: .growing, kg: 5, ageMonths: 8 * 12.0 / 52,
                                breed: "Vizsla", matureKg: 25)
        precondition(estimate(dog).target == 759)
        dog.activity = .working
        precondition(estimate(dog).target == 759)
        dog.matureKg = 10
        precondition(estimate(dog).target == 624)
        dog.matureKg = 4
        unsupported(dog)
        dog.matureKg = .nan
        unsupported(dog)
        dog.matureKg = nil
        precondition(estimate(dog).target == 702)
        dog.ageMonths = 4
        precondition(estimate(dog).target == 468)
        dog.matureKg = 25
        dog.ageMonths = 1.8
        unsupported(dog)
        dog.ageMonths = 12
        unsupported(dog)

        // Choose a weight whose metabolic mass is exactly 8. Never multiply
        // age, activity and reproductive factors into one another.
        dog = FeedingEnergy(species: .dog, stage: .fixed, kg: 16, ageMonths: 11)
        unsupported(dog)
        dog.ageMonths = 18
        precondition(estimate(dog).target == 1_040)
        dog.ageMonths = 36
        precondition(estimate(dog).target == 880)
        dog.ageMonths = 85
        precondition(estimate(dog).target == 760)
        dog.activity = .moderate
        precondition(estimate(dog).target == 880)
        dog.activity = .vigorous
        dog.breed = " GREAT DANE "
        precondition(estimate(dog).target == 1_000 && estimate(dog).references.last!.contains("Great Dane"))
        let fixed = estimate(dog).references
        dog.stage = .intact
        precondition(estimate(dog).references != fixed)
        dog.breed = "Newfoundland"
        precondition(estimate(dog).references.last!.contains("Newfoundland"))
        dog.activity = .working
        precondition(estimate(dog).range == 1_200...1_400)
        dog.activity = .extreme
        unsupported(dog)

        dog.stage = .pregnant
        dog.week = 4
        precondition(estimate(dog).target == 1_056)
        dog.week = 5
        precondition(estimate(dog).target == 1_472)
        dog.stage = .nursing
        dog.litter = 4
        unsupported(dog) // week 5
        dog.week = 1
        precondition(estimate(dog).target == 2_312)
        dog.litter = 5
        precondition(estimate(dog).target == 2_456)
        dog.week = 4
        dog.litter = 8
        precondition(estimate(dog).target == 3_925)
        dog.kg = 100
        precondition(estimate(dog).target == nil) // display only, no clamping
        dog.litter = 9
        unsupported(dog)
        dog.litter = 0
        unsupported(dog)

        var cat = FeedingEnergy(species: .cat, stage: .growing, kg: 1, ageMonths: 3)
        precondition(estimate(cat).range == 200...250)
        cat.ageMonths = 4
        precondition(estimate(cat).range == 175...200)
        cat.ageMonths = 9
        precondition(estimate(cat).target == 150)
        cat.ageMonths = 24
        cat.kg = 4
        cat.stage = .intact
        precondition(estimate(cat).target == 253)
        cat.indoorCat = true
        precondition(estimate(cat).target == 190)
        cat.stage = .pregnant
        precondition(estimate(cat).target == 354)
        cat.stage = .nursing
        unsupported(cat)
        cat.week = 1
        cat.litter = 2
        precondition(estimate(cat).target == 318)
        cat.week = 3
        cat.litter = 3
        precondition(estimate(cat).target == 541)
        cat.week = 7
        cat.litter = 5
        precondition(estimate(cat).target == 477)
        cat.week = 8
        unsupported(cat)

        cat.stage = .fixed
        cat.needsIndividualPlan = true
        unsupported(cat)
        cat.needsIndividualPlan = false
        for invalid: Double in [0, -1, .nan, .infinity, 1e100] {
            cat.kg = invalid
            unsupported(cat)
        }
        cat.kg = 4
        cat.ageMonths = .nan
        unsupported(cat)
        precondition(abs(FeedingEnergy.WeightUnit.lb.kilograms(10) - 4.5359237) < 1e-8)
        let profile = try JSONDecoder().decode(PlannerProfile.self,
            from: Data(#"{"species":"dog","weightKG":5,"ageYears":0.2,"status":"intact","activity":"active"}"#.utf8))
        precondition(profile.stage == .growing && profile.effort == .vigorous)
        let empty = try JSONDecoder().decode(PlannerProfile.self, from: Data("{}".utf8))
        precondition(empty.weightKG == nil && empty.ageYears == nil && empty.effort == .unknown)
        print("Passed age, activity, breed, growth, pregnancy, nursing, species, bounds, units and profile checks")
    }
}
