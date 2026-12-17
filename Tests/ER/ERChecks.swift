import Foundation

@main
struct ERChecks {
    static func main() throws {
        let fixture = #"""
        {
          "pet":{"id":"demo","name":"Test","chip":"00001234",
            "care":{"owner":{"phone":"+1 (555) 555-0155"},
              "directives":{"stabilizationChoice":"no","stabilization":"stale"},
              "parasitePrevention":{"name":"Monthly Chew","dayOfMonth":7},
              "medTracker":[
                {"name":"Monthly-Chew","lastDose":"2026-11-07T12:00:00.000Z","preventative":true},
                {"name":"Quarterly","indefinite":true,"intervalHours":2160,"lastDose":"2026-12-01T10:00:00Z","preventative":true},
                {"name":"Old","intervalHours":720,"lastDose":"2026-10-01T12:00:00Z","dosesGiven":1,"qty":1,"preventative":true},
                {"name":"Unflagged","indefinite":true,"intervalHours":720}
              ]}},
          "records":[
            {"date":"2019-05-10","vaccines":[
              {"name":"DHLPP","nextDue":"2019-06-24","reminder":true},
              {"name":"Wellness blood work","nextDue":"2020-05-12","reminder":true},
              {"name":"Manufacturer field","nextDue":"2026-10-31"}]},
            {"date":"2026-04-18","vaccines":[
              {"name":"DA2PP","nextDue":"2027-05-12"},
              {"name":"Annual Testing","nextDue":"2027-05-01"},
              {"name":"Bordetella","nextDue":"2027-02-15","reminder":true},
              {"name":"Rabies","nextDue":"2026-12-16","reminder":true},
              {"name":"4DX","nextDue":"bad date"},
              {"name":"CIV"}]},
            {"date":"2026-11-01","type":"Invoice","vaccines":[
              {"name":"DHPP","nextDue":"2028-05-12","reminder":true},
              {"name":"Rabies","nextDue":"unreadable","reminder":true}]},
            {"date":"2026-12-08","type":"Preventative Care","title":"Self-administered preventative (home)",
             "meds":[{"name":"Monthly Chew"}]},
            {"petId":"someone-else","date":"2026-10-01","vaccines":[{"name":"Rabies","nextDue":"2030-10-01"}]}
          ]
        }
        """#
        let now = ERDate.day("2026-12-17")!
        let data = Data(fixture.utf8)
        let p = try ERProfile(data: data, token: "demo.secret", now: now)
        let table = p.vaccines
        precondition(p.chip == "Chip •••••34" && p.stabilization == "Not pre-authorized")
        precondition(p.owner.callURL?.absoluteString == "tel:+15555550155")
        precondition((try? ERProfile(data: data, token: "other.secret")) == nil)
        precondition(table.count == 8)
        precondition(table.prefix(6).map(\.name) == ["Rabies", "Monthly Chew", "Bordetella", "Quarterly", "Annual Wellness Testing", "DA2P/DHPP"])
        precondition(table[0].given == nil && table[0].status(on: now).label == "Overdue 1d")
        let monthly = table[1]
        precondition(monthly.given == "2026-12-08" && monthly.due == "2027-01-07")
        precondition(monthly.status(on: now).label == "Current")
        precondition(monthly.status(on: ERDate.day("2027-01-04")!).label == "Due in 3d")
        precondition(monthly.status(on: ERDate.day("2027-01-07")!).label == "Due today")
        precondition(monthly.status(on: ERDate.day("2027-01-10")!).label == "Due 3d ago")
        precondition(monthly.status(on: ERDate.day("2027-01-11")!).label == "Overdue 4d")
        precondition(table[2].given == "2026-02-15" && table[2].inferred)
        precondition(table[2].status(on: now).label == "Due in 60d")
        precondition(table[3].due == "2027-03-01" && table[3].cadence == "every 3 months")
        precondition(table[5].given == "2026-04-18" && table[5].due == "2028-05-12")
        precondition(table.first { $0.name == "Annual Heartworm Test" }?.status(on: now).label == "Invalid Date")
        precondition(table.first { $0.name == "Canine Influenza" }?.status(on: now).label == "No due date")
        precondition(ERDate.formatted("2027-01-07") != "—" && ERDate.formatted(nil) == "—")
        print("ER summary passed category, history, reminder, certificate, prevention, date, badge and owner scope checks")
    }
}
