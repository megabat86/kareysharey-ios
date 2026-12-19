import SwiftUI

struct ERPreventionSection: View {
    let profile: ERProfile
    let wide: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showCertificate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Vaccination & Prevention Status", systemImage: "syringe.fill")
                .font(.headline)
            if profile.vaccines.isEmpty {
                Text("No vaccinations or preventatives recorded.").font(.subheadline).foregroundStyle(Theme.sub)
            } else {
                // A row's day count should still be correct if the card stays open overnight.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let items = profile.vaccines
                    if wide && textSize <= .large && items.count > 1 {
                        let half = (items.count + 1) / 2
                        HStack(alignment: .top, spacing: 14) {
                            table(Array(items.prefix(half)), at: context.date)
                            table(Array(items.dropFirst(half)), at: context.date)
                        }
                    } else {
                        table(items, at: context.date)
                    }
                }
                if profile.vaccines.contains(where: { $0.cadence == nil }) {
                    Button { showCertificate = true } label: {
                        Label("Vaccination certificate (PDF)", systemImage: "arrow.down.doc")
                            .font(.subheadline.bold()).frame(minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: $showCertificate) { ERVaccinationCertificate(profile: profile) }
    }

    private func table(_ items: [ERProfile.Vaccination], at date: Date) -> some View {
        VStack(spacing: 0) {
            if !textSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    Text("Item").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Next due").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Status").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption2.bold()).textCase(.uppercase).tracking(0.45)
                .foregroundStyle(Theme.sub)
                .padding(.horizontal, 9).padding(.vertical, 9)
                .background(Theme.adaptive(0xFBFAF8, 0x243C53))
            }
            ForEach(items.indices, id: \.self) { index in
                Divider()
                let item = items[index]
                let status = item.status(on: date)
                let next = ERDate.formatted(item.due)
                let cadence = item.cadence.map { " (\($0))" } ?? ""
                Group {
                    if textSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(item.name + cadence).fontWeight(.semibold)
                            Text("Next due \(next)")
                            ERStatusPill(status: status)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .top, spacing: 0) {
                            (Text(item.name).bold() + Text(cadence).font(.caption2).foregroundColor(Theme.sub))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.trailing, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(next)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.trailing, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ERStatusPill(status: status)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.footnote)
                .padding(.horizontal, 9).padding(.vertical, 9)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.name)\(cadence), next due \(next), \(status.label)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }
}

private struct ERStatusPill: View {
    let status: ERStatus
    private var colors: (Color, Color) {
        switch status.tone {
        case .current: return (Theme.adaptive(0x116E35, 0x9BE8C7), Theme.adaptive(0xDCFCE7, 0x124338))
        case .warning: return (Theme.adaptive(0x934107, 0xFFDB8F), Theme.adaptive(0xFEF3C7, 0x514023))
        case .overdue: return (Theme.alert, Theme.alertGround)
        case .missing: return (Theme.sub, Theme.ground)
        }
    }

    var body: some View {
        Text(status.label).font(.caption2.bold()).foregroundStyle(colors.0)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(colors.1, in: RoundedRectangle(cornerRadius: 15))
    }
}

struct ERPreventativeRow: View {
    let item: ERProfile.Vaccination
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.dayOfMonth == nil ? "Preventative" : "Parasite Prevention").font(.subheadline.bold())
            Text([item.name, item.note].compactMap { $0 }.joined(separator: " · ")).font(.subheadline)
            if let day = item.dayOfMonth { Text("Monthly on day \(day)") }
            else if let cadence = item.cadence { Text(cadence.prefix(1).uppercased() + cadence.dropFirst()) }
            HStack {
                Text("Next dose \(ERDate.formatted(item.due))").foregroundStyle(Theme.sub)
                Spacer()
                ERStatusPill(status: item.status(on: .now))
            }
            if item.monthly, let last = ERDate.day(item.given),
               ERDate.utc.startOfDay(for: .now).timeIntervalSince(last) >= 42 * 86400 {
                Label("42 days or more since the last recorded dose. Check with your veterinarian before the next dose.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.alert)
            }
        }.font(.footnote)
    }
}
