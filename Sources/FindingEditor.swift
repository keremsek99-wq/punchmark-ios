import SwiftUI
import UIKit

/// Fast repeat visits start with the same room and trade, but a new number,
/// no inherited evidence, and no inherited urgency or deadline.
enum CaptureDefaults {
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
    let onSave: () -> Void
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

    init(siteID: UUID, item: Finding, onSave: @escaping () -> Void) {
        self.siteID = siteID
        self.onSave = onSave
        _item = State(initialValue: item)
        _original = State(initialValue: item)
        _followUp = State(initialValue: item.number != 0)
    }

    private var isNew: Bool { item.number == 0 }
    private var busy: Bool { loadingBefore || loadingAfter }
    private var changed: Bool { item != original }
    private var canSave: Bool { item.valid && !busy }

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
                            Label("\(lastSaved) saved. Room and trade carried forward.", systemImage: "checkmark.circle.fill")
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
            .navigationTitle(isNew ? "New finding" : item.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(!changed && lastSaved != nil ? "Done" : "Cancel") {
                        if changed { discard = true } else { dismiss() }
                    }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave || !changed)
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
            ActionBar(label: "Save & add next", symbol: "plus.circle.fill") { save(next: true) }
                .disabled(!canSave).opacity(canSave ? 1 : 0.5)
        } else if followUp {
            let closed = item.status == .closed
            ActionBar(label: closed ? "Reopen & save" : "Mark closed & save",
                      symbol: closed ? "arrow.uturn.backward" : "checkmark.circle.fill") {
                save(status: closed ? .open : .closed)
            }
            .disabled(!canSave).opacity(canSave ? 1 : 0.5)
        }
    }

    @ViewBuilder
    private var capture: some View {
        VStack(alignment: .leading, spacing: 10) {
            Marker("Before · Initial visit")
            CapturePhotoStrip(keys: $item.before, pending: $pending, working: $loadingBefore)
        }.captureCard()

        VStack(alignment: .leading, spacing: 13) {
            TextField("What needs fixing?", text: $item.title.limited(80), axis: .vertical)
                .font(.headline).lineLimit(1...3).accessibilityLabel("Finding title")
            Divider()
            CaptureField(symbol: "mappin.and.ellipse", label: "Room, floor or area",
                         value: $item.location.limited(55), choices: rooms)
            Divider()
            CaptureField(symbol: "person.2", label: "Trade or person (optional)",
                         value: $item.assignee.limited(45), choices: trades)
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
    }

    private func save(next: Bool = false, status: FindingStatus? = nil) {
        guard canSave else { return }
        do {
            guard var site = ledger.site(siteID) else { throw LedgerError.missing }
            guard isNew || site.findings.contains(where: { $0.id == item.id }) else { throw LedgerError.missing }
            var candidate = item
            if let status { candidate.status = status }
            try site.put(candidate)
            try ledger.save(site, photos: pending)
            onSave()
            if next {
                lastSaved = site.findings.first(where: { $0.id == candidate.id })?.label
                let fresh = CaptureDefaults.next(after: candidate)
                pending = [:]
                original = fresh
                item = fresh
                more = false
                refreshChoices()
            } else {
                dismiss()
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
                    } label: { Image(systemName: "list.bullet").frame(width: 35, height: 34) }
                        .accessibilityLabel("Choose from project")
                }
            }
            if !choices.isEmpty && value.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Array(choices.prefix(5)), id: \.self) { choice in
                            Button(choice) { value = choice }
                                .buttonStyle(.bordered).controlSize(.small).lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}
