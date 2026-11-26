import SwiftUI

struct RecordsView: View {
    @State private var section = 0
    private let sections = ["Clinical", "Financial", "Correspondence"]

    private let clinical = [
        ("VCA - Radiation Oncology Consult", "Nov 23, 2026"),
        ("VCA - Care Instructions", "Nov 23, 2026"),
        ("DoveLewis - Recheck and Biopsy", "Nov 11, 2026")
    ]
    private let financial = [
        ("VCA - Invoice: Radiation Follow-up", "$1,416.65"),
        ("VCA - Invoice: Radiation Treatment", "$2,586.95"),
        ("VCA - Estimate: Palliative RT", "$3,324.35 – $3,823.00")
    ]
    private let mail = [
        ("East Padden Animal Hospital", "Refill request"),
        ("Insurer claims team", "Re: New Claim")
    ]

    var body: some View {
        Screen("Records") {
            ScrollView {
                VStack(spacing: 10) {
                    SampleBanner()
                    Picker("Section", selection: $section) {
                        ForEach(0..<sections.count, id: \.self) { index in
                            Text(sections[index]).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)

                    Card {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                if index > 0 { Divider() }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.0)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(Theme.ink)
                                    Text(row.1)
                                        .font(.footnote)
                                        .foregroundStyle(Theme.sub)
                                }
                                .padding(.vertical, 9)
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private var rows: [(String, String)] {
        switch section {
        case 0: return clinical
        case 1: return financial
        default: return mail
        }
    }
}
