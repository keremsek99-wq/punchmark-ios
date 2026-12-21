import Foundation
import Combine

enum FindingStatus: String, CaseIterable, Codable, Identifiable {
    case open = "Open"
    case underway = "In progress"
    case closed = "Closed"
    var id: String { rawValue }
}

enum FindingPriority: String, CaseIterable, Codable, Identifiable {
    case normal = "Normal"
    case high = "High"
    case urgent = "Urgent"
    var id: String { rawValue }
    var weight: Int {
        switch self { case .normal: return 0; case .high: return 1; case .urgent: return 2 }
    }
}

struct StatusEvent: Codable, Equatable, Identifiable {
    var id = UUID()
    let date: Date
    let status: FindingStatus
}

struct Finding: Identifiable, Codable, Equatable {
    var id = UUID()
    var number = 0
    var title = ""
    var location = ""
    var assignee = ""
    var status: FindingStatus = .open
    var notes = ""
    var response = ""
    var before: [UUID] = []
    var after: [UUID] = []
    var created = Date()
    var updated = Date()
    var priority: FindingPriority = .normal
    var dueDate: Date?
    var events: [StatusEvent] = []
    var lastTransition: Date? { events.last?.date }

    func overdue(at now: Date, calendar: Calendar = .current) -> Bool {
        guard let date = dueDate, status != .closed else { return false }
        return calendar.compare(date, to: now, toGranularity: .day) == .orderedAscending
    }

    var label: String { String(format: "#%03d", number) }
    var valid: Bool { !title.clean.isEmpty && !location.clean.isEmpty }
    var photoKeys: [UUID] { before + after }

    func matches(_ term: String) -> Bool {
        term.clean.isEmpty || [label, title, location, assignee, notes, response, priority.rawValue].contains {
            $0.localizedCaseInsensitiveContains(term.clean)
        }
    }
}

// Decode the original register without losing numbers, attachment references, or timestamps.
extension Finding {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        id = try c.decode(UUID.self, forKey: .id)
        number = try c.decode(Int.self, forKey: .number)
        title = try c.decode(String.self, forKey: .title)
        location = try c.decode(String.self, forKey: .location)
        assignee = try c.decode(String.self, forKey: .assignee)
        status = try c.decode(FindingStatus.self, forKey: .status)
        notes = try c.decode(String.self, forKey: .notes)
        response = try c.decode(String.self, forKey: .response)
        before = try c.decode([UUID].self, forKey: .before)
        after = try c.decode([UUID].self, forKey: .after)
        created = try c.decode(Date.self, forKey: .created)
        updated = try c.decode(Date.self, forKey: .updated)
        priority = try c.decodeIfPresent(FindingPriority.self, forKey: .priority) ?? .normal
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        events = try c.decodeIfPresent([StatusEvent].self, forKey: .events) ?? []
    }
}

struct Site: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var client = ""
    var inspector = ""
    var updated = Date()
    var findings: [Finding] = []
    private(set) var nextNumber = 1
    var walkStarted: Date?
    var isDemo: Bool?

    init(name: String = "", client: String = "", inspector: String = "") {
        self.name = name
        self.client = client
        self.inspector = inspector
    }

    var openCount: Int { findings.filter { $0.status != .closed }.count }
    var closedCount: Int { findings.count - openCount }
    var fraction: Double { findings.isEmpty ? 0 : Double(closedCount) / Double(findings.count) }
    var photoKeys: Set<UUID> { Set(findings.flatMap(\.photoKeys)) }

    mutating func put(_ input: Finding, now: Date = Date()) throws {
        guard input.valid else { throw LedgerError.incomplete }
        var updatedFinding = input
        updatedFinding.title = input.title.clean
        updatedFinding.location = input.location.clean
        updatedFinding.assignee = input.assignee.clean
        if let index = findings.firstIndex(where: { $0.id == input.id }) {
            let old = findings[index]
            updatedFinding.number = old.number
            updatedFinding.created = old.created
            updatedFinding.updated = old.updated
            updatedFinding.events = old.events
            if updatedFinding.status != old.status {
                updatedFinding.events.append(StatusEvent(date: now, status: updatedFinding.status))
            }
            guard updatedFinding != old else { return }
            updatedFinding.updated = now
            findings[index] = updatedFinding
        } else {
            updatedFinding.number = nextNumber
            updatedFinding.created = now
            updatedFinding.updated = now
            updatedFinding.events = [StatusEvent(date: now, status: input.status)]
            nextNumber += 1
            findings.append(updatedFinding)
        }
        updated = now
    }

    static func sample() throws -> Site {
        var sample = Site(name: "West Pier renovation", client: "Sample project", inspector: "Site team")
        sample.isDemo = true
        try sample.put(Finding(title: "Align cabinet doors", location: "Kitchen · 2A", assignee: "Joinery",
                               notes: "Even out the reveal between the upper doors and check the soft-close hinges."))
        try sample.put(Finding(title: "Repair chipped tile", location: "Lobby · north wall", assignee: "Stoneworks",
                               status: .underway, notes: "Replace the tile beside the reception desk.",
                               response: "Matching tile ordered. Return after installation."))
        try sample.put(Finding(title: "Remove paint marks", location: "East stair · landing", assignee: "Finish team",
                               status: .closed, notes: "Clean the handrail.", response: "Finish checked on the second walk."))
        let now = Date()
        sample.findings[0].priority = .high
        sample.findings[0].dueDate = Calendar.current.date(byAdding: .day, value: 2, to: now)
        sample.findings[1].priority = .urgent
        sample.findings[1].dueDate = Calendar.current.date(byAdding: .day, value: -1, to: now)
        return sample
    }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// No register entry is written when this in-memory route is opened or dismissed.
struct PunchStart: Identifiable {
    let id = UUID()
    let siteID: UUID
    let newSite: Site?
    let finding: Finding

    init(existing site: Site, finding: Finding = Finding()) {
        siteID = site.id
        newSite = nil
        self.finding = finding
    }

    init(newProjectIn sites: [Site], now: Date = .now) {
        let title = "Site walk · " + now.formatted(.dateTime.month(.abbreviated).day().year())
        let existingNames = Set(sites.map { $0.name.clean.lowercased() })
        var name = title
        var suffix = 1
        while existingNames.contains(name.lowercased()) {
            suffix += 1
            name = "\(title) (\(suffix))"
        }
        let site = Site(name: name)
        siteID = site.id
        newSite = site
        finding = Finding()
    }
}

struct ProjectWork: Identifiable {
    let site: Site
    let first: Finding?
    let late: Int
    let urgent: Int
    var id: UUID { site.id }

    private var rank: Int {
        if late > 0 { return 0 }
        if urgent > 0 { return 1 }
        if first != nil { return 2 }
        return site.findings.isEmpty ? 3 : 4
    }

    static func ordered(_ sites: [Site], now: Date = .now) -> [ProjectWork] {
        sites.compactMap { site -> ProjectWork? in
            guard site.isDemo != true else { return nil }
            let active = WalkFilter(scope: .active).results(in: site, now: now)
            return ProjectWork(site: site, first: active.first,
                               late: active.filter { $0.overdue(at: now) }.count,
                               urgent: active.filter { $0.priority == .urgent }.count)
        }.sorted { left, right in
            if left.rank != right.rank { return left.rank < right.rank }
            if left.late != right.late { return left.late > right.late }
            if left.urgent != right.urgent { return left.urgent > right.urgent }
            if left.site.updated != right.site.updated { return left.site.updated > right.site.updated }
            return left.id.uuidString < right.id.uuidString
        }
    }
}

struct RecordedFinding {
    let finding: Finding
    let milestone: Bool
}

enum LedgerError: LocalizedError {
    case incomplete, missing, unreadable, changed, missingPhoto, duplicateName
    var errorDescription: String? {
        switch self {
        case .incomplete: return "Enter a finding and its location."
        case .missing: return "This project is no longer available."
        case .changed: return "The original finding has changed. Reopen it to see the latest details."
        case .missingPhoto: return "A new photo is missing. Add it again or remove it before saving."
        case .duplicateName: return "A project already has that name. Choose another name or open the existing project."
        case .unreadable: return "Could not open the local project file. Your stored data has been left untouched. Check device storage and try opening PunchMark again."
        }
    }
}

/// Photos are immutable. Only retire an older photo after its replacement is safely on disk.
@MainActor
final class PunchLedger: ObservableObject {
    @Published private(set) var sites: [Site] = []
    @Published private(set) var locked = false
    let directory: URL
    private let fm = FileManager.default
    private var index: URL { directory.appendingPathComponent("projects-v1.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                                in: .userDomainMask)[0]
            .appendingPathComponent("PunchMark", isDirectory: true)
        do {
            try fm.createDirectory(at: self.directory, withIntermediateDirectories: true)
            let data: Data
            do { data = try Data(contentsOf: index) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
            sites = try JSONDecoder().decode([Site].self, from: data)
        } catch {
            locked = true
        }
    }

    func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".jpg") }
    func site(_ id: UUID) -> Site? { sites.first { $0.id == id } }

    /// Resolve the current project at commit time. The first finding, project
    /// metadata and any photos become visible together only after disk success.
    func record(_ item: Finding, original: Finding, siteID: UUID, newSite: Site? = nil,
                photos: [UUID: Data] = [:]) throws -> RecordedFinding {
        guard !locked else { throw LedgerError.unreadable }
        guard item.id == original.id else { throw LedgerError.changed }
        var target: Site
        if var draft = newSite {
            guard draft.id == siteID, site(siteID) == nil, draft.isDemo != true,
                  draft.findings.isEmpty, original.number == 0 else { throw LedgerError.changed }
            draft.name = draft.name.clean
            guard !sites.contains(where: { $0.name.clean.caseInsensitiveCompare(draft.name) == .orderedSame })
            else { throw LedgerError.duplicateName }
            target = draft
        } else {
            guard let existing = site(siteID) else { throw LedgerError.missing }
            target = existing
        }
        let prior = target.findings.first { $0.id == item.id }
        guard (original.number == 0 ? prior == nil : prior == original) else { throw LedgerError.changed }
        let added = Set(item.photoKeys).subtracting(prior?.photoKeys ?? [])
        guard added.allSatisfy({ photos[$0]?.isEmpty == false }) else { throw LedgerError.missingPhoto }
        try target.put(item)
        guard let saved = target.findings.first(where: { $0.id == item.id }) else { throw LedgerError.missing }
        try save(target, photos: photos)
        let closed = prior?.status != .closed && saved.status == .closed
        return RecordedFinding(finding: saved, milestone: target.isDemo != true && (prior == nil || closed))
    }

    func save(_ site: Site, photos: [UUID: Data] = [:]) throws {
        guard !site.name.clean.isEmpty else { throw LedgerError.missing }
        var next = sites.filter { $0.id != site.id }
        next.insert(site, at: 0)
        try commit(next, photos: photos)
    }

    func remove(_ id: UUID) throws {
        try commit(sites.filter { $0.id != id }, photos: [:])
    }

    private func commit(_ next: [Site], photos: [UUID: Data]) throws {
        guard !locked else { throw LedgerError.unreadable }
        let old = Set(sites.flatMap(\.photoKeys))
        let kept = Set(next.flatMap(\.photoKeys))
        var written: [UUID] = []
        do {
            for (key, bytes) in photos where kept.contains(key) && !old.contains(key) {
                try bytes.write(to: file(key), options: [.atomic, .completeFileProtection])
                written.append(key)
            }
            try JSONEncoder().encode(next).write(to: index, options: [.atomic, .completeFileProtection])
        } catch {
            for key in written { try? fm.removeItem(at: file(key)) }
            throw error
        }
        sites = next
        for key in old.subtracting(kept) { try? fm.removeItem(at: file(key)) }
    }
}
