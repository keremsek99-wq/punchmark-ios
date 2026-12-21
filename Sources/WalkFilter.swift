import Foundation

/// A finding number only makes sense inside its project. Keep both IDs
/// through sorting, filtering and editing, even for identical room names.
struct FollowUpItem: Identifiable {
    struct ID: Hashable {
        let site: UUID
        let finding: UUID
    }
    enum Group: String, CaseIterable {
        case late = "Overdue"
        case urgent = "Urgent"
        case today = "Due today"
        case upcoming = "Other open items"
    }
    let siteID: UUID
    let siteName: String
    let item: Finding
    var id: ID { ID(site: siteID, finding: item.id) }

    static func sections(in sites: [Site], search: String = "", now: Date = .now,
                         calendar: Calendar = .current) -> [Group: [Self]] {
        let term = search.clean
        var result = [Group: [Self]]()
        for site in sites where site.isDemo != true {
            let matchesSite = term.isEmpty || site.name.localizedCaseInsensitiveContains(term)
            for item in site.findings where item.status != .closed {
                guard matchesSite || item.matches(term) else { continue }
                let group: Group
                if item.overdue(at: now, calendar: calendar) { group = .late }
                else if item.priority == .urgent { group = .urgent }
                else if let due = item.dueDate, calendar.isDate(due, inSameDayAs: now) { group = .today }
                else { group = .upcoming }
                result[group, default: []].append(Self(siteID: site.id, siteName: site.name, item: item))
            }
        }
        return result.mapValues { rows in
            rows.sorted { a, b in
                if a.item.priority != b.item.priority { return a.item.priority.weight > b.item.priority.weight }
                let left = a.item.dueDate ?? Date.distantFuture
                let right = b.item.dueDate ?? Date.distantFuture
                if left != right { return left < right }
                if a.siteName != b.siteName { return a.siteName.localizedStandardCompare(b.siteName) == .orderedAscending }
                if a.siteID != b.siteID { return a.siteID.uuidString < b.siteID.uuidString }
                return a.item.number < b.item.number
            }
        }
    }
}

enum WalkScope: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case late = "Overdue"
    case closed = "Closed"
    case changes = "This walk"
    var id: String { rawValue }
}

struct WalkFilter: Equatable {
    var scope: WalkScope = .all
    var assignee: String?
    var search = ""
    var urgentFirst = true

    var hasRestrictions: Bool { assignee != nil || scope != .all || !search.clean.isEmpty }
    func matches(_ item: Finding, in site: Site, now: Date) -> Bool {
        guard item.matches(search), assignee == nil || item.assignee == assignee else { return false }
        switch scope {
        case .all: return true
        case .active: return item.status != .closed
        case .late: return item.overdue(at: now)
        case .closed: return item.status == .closed
        case .changes: return site.walkStarted.map { item.updated >= $0 } ?? false
        }
    }

    func results(in site: Site, now: Date = Date()) -> [Finding] {
        let list = site.findings.filter { matches($0, in: site, now: now) }
        if !urgentFirst { return list.sorted { $0.number < $1.number } }
        return list.sorted { lhs, rhs in
            let leftOpen = lhs.status != .closed
            let rightOpen = rhs.status != .closed
            if leftOpen != rightOpen { return leftOpen }
            if leftOpen {
                let leftLate = lhs.overdue(at: now)
                let rightLate = rhs.overdue(at: now)
                if leftLate != rightLate { return leftLate }
                if lhs.priority != rhs.priority { return lhs.priority.weight > rhs.priority.weight }
                let leftDue = lhs.dueDate ?? Date.distantFuture
                let rightDue = rhs.dueDate ?? Date.distantFuture
                if leftDue != rightDue { return leftDue < rightDue }
            }
            if lhs.updated != rhs.updated { return lhs.updated > rhs.updated }
            return lhs.number < rhs.number
        }
    }
}

extension Site {
    var assignees: [String] {
        Array(Set(findings.map(\.assignee))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var visitRows: [Finding] {
        guard let date = walkStarted else { return [] }
        return findings.filter { $0.updated >= date }
    }
    mutating func beginWalk(now: Date = Date()) {
        walkStarted = now
        updated = now
    }
}
