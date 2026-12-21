import Foundation
import SwiftUI

enum BriefWindow: String, CaseIterable {
    case active = "All active"
    case today = "Through today"
    case week = "Next 7 days"

    func includes(_ due: Date?, now: Date, calendar: Calendar) -> Bool {
        if self == .active { return true }
        guard let due, let end = calendar.date(byAdding: .day, value: self == .today ? 1 : 7,
                                               to: calendar.startOfDay(for: now)) else { return false }
        return due < end
    }

    var help: String {
        switch self {
        case .active: return "Includes work without a due date."
        case .today: return "Overdue items and work due today."
        case .week: return "Overdue items, today and the following six days."
        }
    }
}

/// The share target is a single, read-only text snapshot. Never pass the ledger,
/// client details, photos or private notes to the system share sheet.
struct TradeBrief: Identifiable {
    let id: String
    let count: Int
    let late: Int
    let text: String
}

struct TradeBriefs {
    let lists: [TradeBrief]
    let unassignedCount: Int

    init(site: Site, window: BriefWindow, now: Date, calendar: Calendar = .current) {
        let active = site.findings.filter { $0.status != .closed }
        unassignedCount = active.filter { $0.assignee.clean.isEmpty }.count
        let eligible = active.filter {
            !$0.assignee.clean.isEmpty && window.includes($0.dueDate, now: now, calendar: calendar)
        }
        let byTrade = Dictionary(grouping: eligible) { $0.assignee.clean }
        let date = DateFormatter()
        date.dateStyle = .medium
        date.timeStyle = .none
        date.calendar = calendar
        date.timeZone = calendar.timeZone

        func oneLine(_ value: String) -> String {
            value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        func start(_ value: Date?) -> Date {
            value.map { calendar.startOfDay(for: $0) } ?? .distantFuture
        }
        func byDeadline(_ a: Finding, _ b: Finding) -> Bool {
            let left = start(a.dueDate), right = start(b.dueDate)
            if left != right { return left < right }
            if a.priority != b.priority { return a.priority.weight > b.priority.weight }
            return a.number < b.number
        }
        lists = byTrade.map { trade, findings in
            let ordered = findings.sorted(by: byDeadline)
            let late = ordered.filter { $0.overdue(at: now, calendar: calendar) }.count
            let heading = [
                "\(oneLine(site.name)) · \(oneLine(trade))",
                "\(window.rawValue) · \(date.string(from: now))",
                "\(ordered.count) active · \(late) overdue"
            ].joined(separator: "\n")
            let blocks = ordered.map { item -> String in
                let deadline: String
                if let due = item.dueDate {
                    let label = item.overdue(at: now, calendar: calendar) ? "Overdue" : "Due"
                    deadline = "\(label) \(date.string(from: due))"
                } else {
                    deadline = "No due date"
                }
                let priority = item.priority == .normal ? "" : " · \(item.priority.rawValue)"
                return "\(item.label) \(oneLine(item.title))\n\(oneLine(item.location))\n" +
                    "\(deadline)\(priority) · \(item.status.rawValue)"
            }
            let message = ([heading] + blocks + ["Please confirm when each item is ready for recheck."])
                .joined(separator: "\n\n")
            return TradeBrief(id: trade, count: ordered.count, late: late, text: message)
        }.sorted {
            if $0.late != $1.late { return $0.late > $1.late }
            return $0.id.localizedStandardCompare($1.id) == .orderedAscending
        }
    }
}

struct TradeBriefsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var window = BriefWindow.active
    let site: Site
    let now: Date
    let reviewUnassigned: () -> Void

    var body: some View {
        let briefs = TradeBriefs(site: site, window: window, now: now)
        NavigationStack {
            List {
                Section {
                    Text(site.name).font(.headline)
                    Picker("Deadline", selection: $window) {
                        ForEach(BriefWindow.allCases, id: \.self) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }
                } footer: {
                    Text("Uses the entire project, regardless of list filters. \(window.help)")
                }
                Section("Choose a trade") {
                    if briefs.lists.isEmpty {
                        Text(window == .active ? "No active work assigned to a trade." : "No assigned work due in this period.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(briefs.lists) { brief in
                        NavigationLink {
                            TradeBriefPreview(brief: brief)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(brief.id).font(.headline)
                                HStack {
                                    Text("\(brief.count) active")
                                    if brief.late > 0 {
                                        Text("\(brief.late) overdue").fontWeight(.semibold)
                                            .foregroundStyle(.red)
                                    }
                                }.font(.subheadline.monospacedDigit())
                            }.padding(.vertical, 4)
                        }
                    }
                }
                if briefs.unassignedCount > 0 {
                    Section {
                        Button {
                            reviewUnassigned()
                        } label: {
                            Label("Review all unassigned (\(briefs.unassignedCount))", systemImage: "person.crop.circle.badge.questionmark")
                        }
                    } footer: {
                        Text("These findings stay off every brief until you add a trade.")
                    }
                }
            }
            .navigationTitle("Trade briefs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct TradeBriefPreview: View {
    let brief: TradeBrief

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Marker("Message preview")
                Text(verbatim: brief.text)
                    .textSelection(.enabled).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18).background(.white, in: RoundedRectangle(cornerRadius: 14))
                Text("Only the text above is shared. Check the recipient in the share sheet.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding()
        }
        .background(Color.paper)
        .navigationTitle(brief.id)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            ShareLink(item: brief.text) {
                Label("Share brief", systemImage: "square.and.arrow.up")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Color.signal, in: RoundedRectangle(cornerRadius: 13))
                    .foregroundStyle(Color.steel)
            }
            .padding(.horizontal).padding(.vertical, 9).background(.regularMaterial)
        }
    }
}
