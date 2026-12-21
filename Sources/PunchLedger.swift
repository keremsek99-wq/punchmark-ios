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

enum LedgerError: LocalizedError {
    case incomplete, missing, unreadable
    var errorDescription: String? {
        switch self {
        case .incomplete: return "Enter a finding and its location."
        case .missing: return "This project is no longer available."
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
            if fm.fileExists(atPath: index.path) {
                sites = try JSONDecoder().decode([Site].self, from: Data(contentsOf: index))
            }
        } catch {
            locked = true
        }
    }

    func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".jpg") }
    func site(_ id: UUID) -> Site? { sites.first { $0.id == id } }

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
