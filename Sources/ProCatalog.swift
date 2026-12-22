import SwiftUI

enum ProCatalog {
    static let app = "PunchMark"
    static let id = "com.keremsekerci.punchmark.pro"
    static let symbol = "list.clipboard"
    static let title = "Unlimited projects"
    static let headline = "Run every site."
    static let lead = "One project is free. Pro removes the limit and adds spreadsheet exports."
    static let points = ["Unlimited projects.", "Excel and CSV registers with photos and history.", "Trade briefs: send one crew its own list."]
    static let nextStep = "Start another project, or open a report to export Excel and CSV."
    static let free = "One full project with photos, rechecks and signed PDF reports."
    static let data = "Project records and photos are stored on this device. Camera and on-device dictation are optional. Reports can contain names, photos and signatures. Review the selected items before sharing."
    static let spanishPoints = points
    static let spanishTitle = title
    static let spanishHeadline = headline
    static let spanishLead = lead
    static let spanishNextStep = nextStep
    static let spanishFree = free
    static let spanishData = data
    static let privacyURL = "https://keremsek99-wq.github.io/privacy/punchmark.html"
    static let ink = Color.steel

    static let secondProject = ProPitch(headline: "Add your second project.",
                                        lead: "Your first project stays free. Pro removes the limit with one payment.")
    static let spreadsheet = ProPitch(headline: "Export this list to Excel.",
                                      lead: "Pro adds Excel and CSV registers of the findings you select.")
    static let briefs = ProPitch(headline: "Send each crew its own list.",
                                 lead: "Pro groups open work by trade, so each crew sees only its own items.")
    static let firstReport = ProPitch(headline: "Your first report is ready.",
                                      lead: "PDF reports stay free. Pro adds more projects, Excel exports and a list for each crew.")
    static let accent = Color.signal
}

private struct ExampleLabel: View {
    let caption: String
    var body: some View {
        Text(caption.uppercased()).font(.caption.bold()).tracking(0.6)
            .foregroundStyle(.white.opacity(0.86)).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ExampleToggle: View {
    let label: String
    let change: () -> Void
    var body: some View {
        Button(action: change) {
            Label(label, systemImage: "arrow.left.arrow.right")
                .font(.subheadline.bold()).padding(.horizontal, 13).frame(minHeight: 44)
                .foregroundStyle(ProCatalog.ink).background(Color.white, in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct ProExample: View {
    let es: Bool
    @State private var week = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExampleLabel(caption: "Sample brief")
            Text("Tile crew").font(.title2.bold())
            Text(week ? "2 open · 1 overdue" : "1 open · 1 overdue").font(.subheadline.weight(.medium))
            Divider().overlay(Color.white.opacity(0.35))
            Text("#012  Replace chipped tile · Lobby").font(.subheadline)
            if week { Text("#015  Seal grout · West hall").font(.subheadline) }
            ExampleToggle(label: week ? "Through today" : "Include the next 7 days") { week.toggle() }
        }
    }
}
