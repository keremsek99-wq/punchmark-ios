import SwiftUI
import UIKit

/// Fast repeat visits start with the same room and trade, but a new number,
/// no inherited evidence, and no inherited urgency or deadline.
enum CaptureDefaults {
    static let repairs = ["Touch up paint", "Repair chip", "Seal gap", "Align door", "Fix leak", "Replace trim"]
    static let areas = ["Lobby", "Kitchen", "Hallway", "Bathroom", "Bedroom", "Exterior"]

    static func suggestions(_ recent: [String], adding common: [String]) -> [String] {
        var seen = Set<String>()
        return (Array(recent.prefix(4)) + common).filter { seen.insert($0.lowercased()).inserted }
    }

    static func next(after saved: Finding) -> Finding {
        Finding(location: saved.location.clean, assignee: saved.assignee.clean)
    }

    static func recent(_ findings: [Finding], field: KeyPath<Finding, String>) -> [String] {
        var seen = Set<String>()
        return findings.sorted {
            $0.updated == $1.updated ? $0.number > $1.number : $0.updated > $1.updated
        }.compactMap { finding in
            let value = finding[keyPath: field].clean
            guard !value.isEmpty, seen.insert(value.lowercased()).inserted else { return nil }
            return value
        }
    }
}

struct FindingEditor: View {
    @EnvironmentObject private var ledger: PunchLedger
    @Environment(\.dismiss) private var dismiss
    let siteID: UUID
    let onSave: (Finding) -> Void
    private let suggestedName: String
    @State private var pendingSite: Site?
    @State private var item: Finding
    @State private var original: Finding
    @State private var pending: [UUID: Data] = [:]
    @State private var loadingBefore = false
    @State private var loadingAfter = false
    @State private var followUp: Bool
    @State private var more = false
    @State private var remove = false
    @State private var discard = false
    @State private var trouble: String?
    @State private var lastSaved: String?
    @State private var rooms: [String] = []
    @State private var trades: [String] = []
    @State private var repairs: [String] = []

    init(siteID: UUID, item: Finding, newSite: Site? = nil, onSave: @escaping (Finding) -> Void) {
        self.siteID = siteID
        self.onSave = onSave
        suggestedName = newSite?.name ?? ""
        _pendingSite = State(initialValue: newSite)
        _item = State(initialValue: item)
        _original = State(initialValue: item)
        _followUp = State(initialValue: item.number != 0)
    }

    private var isNew: Bool { item.number == 0 }
    private var busy: Bool { loadingBefore || loadingAfter }
    private var changed: Bool {
        item != original || (pendingSite != nil && pendingSite?.name != suggestedName)
    }
    private var canSave: Bool { item.valid && !busy && pendingSite?.name.clean.isEmpty != true }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        Color.clear.frame(height: 0).id("start")
                        if !isNew {
                            Picker("Visit", selection: $followUp) {
                                Text("Follow-up").tag(true)
                                Text("Original finding").tag(false)
                            }.pickerStyle(.segmented).disabled(busy)
                        } else if let lastSaved {
                            Label("\(lastSaved) saved. Ready for the next finding.", systemImage: "checkmark.circle.fill")
                                .font(.footnote.weight(.medium)).foregroundStyle(.teal)
                        }
                        if followUp {
                            revisit
                        } else {
                            capture
                        }
                        if !isNew && !followUp {
                            Button("Delete finding", role: .destructive) { remove = true }
                                .frame(maxWidth: .infinity).padding(.vertical, 10).disabled(busy)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: item.id) { _, _ in proxy.scrollTo("start", anchor: .top) }
                .onChange(of: followUp) { _, _ in proxy.scrollTo("start", anchor: .top) }
            }
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) { actions }
            .navigationTitle(pendingSite != nil ? "First finding" : (isNew ? "New finding" : item.label))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(!changed && lastSaved != nil ? "Done" : "Cancel") {
                        if changed { discard = true } else { dismiss() }
                    }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !isNew { Button("Save") { save() }.disabled(!canSave || !changed) }
                }
            }
            .onAppear { refreshChoices() }
            .interactiveDismissDisabled(changed || busy)
            .confirmationDialog("Delete this finding and its photos?", isPresented: $remove,
                                titleVisibility: .visible) {
                Button("Delete finding", role: .destructive) { deleteFinding() }
            }
            .confirmationDialog("Discard your unsaved changes?", isPresented: $discard,
                                titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .problem($trouble)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if isNew {
            VStack(alignment: .leading, spacing: 5) {
                if !canSave && !busy {
                    Text(requiredHint).font(.footnote).foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { saveAndNext.fixedSize(); saveOne.fixedSize(horizontal: true, vertical: false) }
                        .frame(maxWidth: .infinity)
                    VStack(spacing: 6) { saveOne; saveAndNext }
                }
                .disabled(!canSave).opacity(canSave ? 1 : 0.55)
            }.padding(.horizontal).padding(.vertical, 9).background(.regularMaterial)
        } else if followUp {
            let closed = item.status == .closed
            ActionBar(label: closed ? "Reopen & save" : "Mark closed & save",
                      symbol: closed ? "arrow.uturn.backward" : "checkmark.circle.fill") {
                save(status: closed ? .open : .closed)
            }
            .disabled(!canSave).opacity(canSave ? 1 : 0.5)
        }
    }

    private var requiredHint: String {
        if pendingSite?.name.clean.isEmpty == true { return "Name this project to save it." }
        if item.title.clean.isEmpty && item.location.clean.isEmpty { return "Choose a repair and an area, or type your own." }
        return item.title.clean.isEmpty ? "Add a repair to continue." : "Choose a room, floor or area."
    }

    private var saveOne: some View {
        Button { save() } label: {
            Text("Save finding").font(.headline).padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(Color.steel).background(Color.signal, in: RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain)
    }

    private var saveAndNext: some View {
        Button("Save & add next") { save(next: true) }
            .font(.subheadline.bold()).frame(minHeight: 44)
            .accessibilityHint("Keep this room and trade for the next item.")
    }

    @ViewBuilder
    private var capture: some View {
        if let draft = pendingSite {
            VStack(alignment: .leading, spacing: 6) {
                Marker("New project").foregroundStyle(.secondary)
                TextField("Project name", text: Binding(
                    get: { pendingSite?.name ?? draft.name },
                    set: { pendingSite?.name = String($0.prefix(60)) }
                )).font(.headline).accessibilityLabel("Project name")
                Text("Created when you save this finding.").font(.footnote).foregroundStyle(.secondary)
            }.captureCard()
        } else if isNew, let site = ledger.site(siteID) {
            Label(site.name, systemImage: "building.2")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.steel)
        }

        VStack(alignment: .leading, spacing: 13) {
            TextField("What needs fixing?", text: $item.title.limited(80), axis: .vertical)
                .font(.headline).lineLimit(1...3).accessibilityLabel("Finding title")
            if isNew && item.title.clean.isEmpty {
                QuickChoices(options: CaptureDefaults.suggestions(repairs, adding: CaptureDefaults.repairs),
                             field: "Finding", value: $item.title.limited(80))
            }
            Divider()
            CaptureField(symbol: "mappin.and.ellipse", label: "Room, floor or area",
                         value: $item.location.limited(55), choices: rooms, defaults: isNew ? CaptureDefaults.areas : [])
            Divider()
            CaptureField(symbol: "person.2", label: "Trade or person (optional)",
                         value: $item.assignee.limited(45), choices: trades)
        }.captureCard()

        VStack(alignment: .leading, spacing: 10) {
            Marker("Before · Optional")
            CapturePhotoStrip(keys: $item.before, pending: $pending, working: $loadingBefore)
        }.captureCard()

        VStack(alignment: .leading, spacing: 12) {
            DisclosureGroup(isExpanded: $more) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Priority", selection: $item.priority) {
                        ForEach(FindingPriority.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Toggle("Due date", isOn: Binding(
                        get: { item.dueDate != nil },
                        set: { item.dueDate = $0 ? Calendar.current.startOfDay(for: Date()) : nil }
                    ))
                    if item.dueDate != nil {
                        DatePicker("Due by", selection: Binding(
                            get: { item.dueDate ?? Date() },
                            set: { item.dueDate = Calendar.current.startOfDay(for: $0) }
                        ), displayedComponents: [.date])
                    }
                    Divider()
                    HStack {
                        Marker("Notes")
                        Spacer()
                        DictationButton(text: $item.notes, limit: 500)
                    }
                    TextField("Describe the repair needed", text: $item.notes.limited(500), axis: .vertical)
                        .lineLimit(2...6)
                }.padding(.top, 14)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Priority, due date & notes").font(.subheadline.bold())
                    if !more {
                        Text(detailSummary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }.captureCard()
    }

    private var detailSummary: String {
        var parts = [item.priority.rawValue]
        if let due = item.dueDate { parts.append("Due " + due.formatted(date: .abbreviated, time: .omitted)) }
        if !item.notes.clean.isEmpty { parts.append(item.notes) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var revisit: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let site = ledger.site(siteID) {
                Label(site.name, systemImage: "building.2").font(.subheadline.bold())
            }
            HStack {
                Marker(item.status.rawValue).foregroundStyle(Color.signal)
                Spacer()
                Text(item.created, style: .date).font(.caption)
            }
            Text(item.title).font(.title3.bold())
            Text([item.location, item.assignee].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline)
            if item.priority != .normal || item.dueDate != nil {
                HStack {
                    Text(item.priority.rawValue)
                    if let due = item.dueDate {
                        Text("Due \(due.formatted(date: .abbreviated, time: .omitted))")
                    }
                }.font(.caption.bold()).foregroundStyle(Color.signal)
            }
            if !item.notes.clean.isEmpty { Text(item.notes).font(.callout) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).foregroundStyle(.white)
        .background(Color.steel, in: RoundedRectangle(cornerRadius: 16))

        VStack(alignment: .leading, spacing: 12) {
            if !item.before.isEmpty || !item.after.isEmpty {
                CaptureComparison(before: item.before.first, after: item.after.first, pending: pending)
            }
            Marker("After · Follow-up")
            CapturePhotoStrip(keys: $item.after, pending: $pending, working: $loadingAfter)
            if ledger.site(siteID)?.isDemo == true, (1...3).contains(item.number), item.after.isEmpty {
                Button("Try sample repair photo", systemImage: "photo.badge.plus") {
                    do {
                        guard let image = UIImage(named: "Field\(item.number)-after") else { throw PhotoFailure.unavailable }
                        let key = UUID()
                        pending[key] = try PhotoCodec.encode(image)
                        item.after.append(key)
                    } catch { trouble = error.localizedDescription }
                }.font(.subheadline.bold()).disabled(busy)
            }
        }.captureCard()

        VStack(alignment: .leading, spacing: 12) {
            if item.status != .closed {
                Picker("Status", selection: $item.status) {
                    Text("Open").tag(FindingStatus.open)
                    Text("In progress").tag(FindingStatus.underway)
                }.pickerStyle(.segmented)
            }
            HStack {
                Marker("Follow-up notes")
                Spacer()
                DictationButton(text: $item.response, limit: 500)
            }
            TextField("What changed?", text: $item.response.limited(500), axis: .vertical)
                .lineLimit(2...6)
        }.captureCard()

        if !item.events.isEmpty {
            DisclosureGroup("Status history") {
                VStack(spacing: 13) {
                    ForEach(Array(item.events.reversed())) { event in
                        HStack {
                            Circle().fill(event.status == .closed ? Color.teal : Color.signal)
                                .frame(width: 8, height: 8)
                            Text(event.status.rawValue).font(.subheadline.bold())
                            Spacer()
                            Text(event.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.top, 13)
            }.captureCard()
        }
    }

    private func refreshChoices() {
        guard let site = ledger.site(siteID) else { return }
        rooms = CaptureDefaults.recent(site.findings, field: \.location)
        trades = CaptureDefaults.recent(site.findings, field: \.assignee)
        repairs = CaptureDefaults.recent(site.findings, field: \.title)
    }

    @MainActor private func save(next: Bool = false, status: FindingStatus? = nil) {
        guard canSave else { return }
        do {
            var candidate = item
            if let status { candidate.status = status }
            let result = try ledger.record(candidate, original: original, siteID: siteID,
                                           newSite: pendingSite, photos: pending)
            pendingSite = nil
            onSave(result.finding)
            if next {
                lastSaved = result.finding.label
                let fresh = CaptureDefaults.next(after: result.finding)
                pending = [:]
                original = fresh
                item = fresh
                more = false
                refreshChoices()
            } else {
                dismiss()
                if result.milestone { ReviewMilestone.record() }
            }
        } catch { trouble = error.localizedDescription }
    }

    private func deleteFinding() {
        guard !busy else { return }
        do {
            guard var site = ledger.site(siteID) else { throw LedgerError.missing }
            site.findings.removeAll { $0.id == item.id }
            site.updated = Date()
            try ledger.save(site)
            dismiss()
        } catch { trouble = error.localizedDescription }
    }
}

private extension View {
    func captureCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct CaptureField: View {
    let symbol: String
    let label: String
    @Binding var value: String
    let choices: [String]
    var defaults: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22)
                TextField(label, text: $value).accessibilityLabel(Text(label))
                if !choices.isEmpty {
                    Menu {
                        ForEach(choices, id: \.self) { choice in
                            Button(choice) { value = choice }
                        }
                    } label: { Image(systemName: "list.bullet").frame(width: 44, height: 44) }
                        .accessibilityLabel("Choose from project")
                }
            }
            if (!choices.isEmpty || !defaults.isEmpty) && value.clean.isEmpty {
                QuickChoices(options: CaptureDefaults.suggestions(choices, adding: defaults), field: label, value: $value)
            }
        }
    }
}

private struct QuickChoices: View {
    let options: [String]
    let field: String
    @Binding var value: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(options, id: \.self) { title in
                    Button { value = title } label: {
                        Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .background(Color.paper, in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(field), \(title)")
                }
            }
        }
    }
}
