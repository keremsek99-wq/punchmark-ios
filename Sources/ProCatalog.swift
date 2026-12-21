import SwiftUI

enum ProCatalog {
    static let app = "PunchMark"
    static let id = "com.keremsekerci.punchmark.pro"
    static let symbol = "list.clipboard"
    static let title = "Trade briefs"
    static let headline = "Send one crew its list."
    static let lead = "Group open work by trade and deadline before your next site walk."
    static let points = ["Pick a trade and a time window.","See overdue work first.","Review the text before sharing."]
    static let nextStep = "Open a project and choose Trade briefs from the project menu."
    static let free = "Projects, site photos, rechecks, PDF, Excel and CSV reports."
    static let data = "Project records and photos are stored on this device. Camera and on-device dictation are optional. Reports can contain names, photos and signatures. Review the selected items before sharing."
    static let spanishPoints = ["Group open items by assigned trade.", "Focus on overdue work or the coming week.", "Check the text before sharing it with one crew."]
    static let ink = Color.steel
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
