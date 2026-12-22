import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreTransferable

/// An empty filtered view must never silently broaden into the full project.
/// Resolve visible IDs against this project's records before offering any format.
struct ReportScope: Equatable {
    enum Source: Hashable { case visible, project }
    enum Trade: Hashable { case all, only(String) }

    var source: Source
    var trade: Trade = .all

    init(site: Site, visible: [Finding]) {
        source = Set(visible.map(\.id)) == Set(site.findings.map(\.id)) ? .project : .visible
    }
    func pool(site: Site, visible: [Finding]) -> [Finding] {
        // Preserve the field team's on-screen priority ordering without trusting
        // stale copies of a finding or repeating duplicate IDs.
        var records: [UUID: Finding] = [:]
        for item in site.findings { records[item.id] = item }
        let selected = visible.compactMap { records.removeValue(forKey: $0.id) }
        return source == .project && !records.isEmpty ? site.findings : selected
    }
    func selected(site: Site, visible: [Finding]) -> [Finding] {
        let list = pool(site: site, visible: visible)
        switch trade {
        case .all: return list
        case .only(let name): return list.filter { $0.assignee == name }
        }
    }
    var label: String {
        switch trade {
        case .all: return source == .visible ? "Current list" : "All findings"
        case .only(let name):
            let who = name.isEmpty ? "Unassigned" : name
            return source == .visible ? "Filtered / " + who : "Assignee / " + who
        }
    }
}

struct ReportPanel: View {
    @EnvironmentObject private var store: PunchLedger
    @EnvironmentObject private var access: ProAccess
    @Environment(\.dismiss) private var dismiss
    @State private var paywall = false
    let site: Site
    let visible: [Finding]
    private let onPreview: () -> Void
    @State private var scope: ReportScope
    @State private var inspector: String
    @State private var logoItem: PhotosPickerItem?
    @State private var logo: Data?
    @State private var strokes: [[CGPoint]] = []
    @State private var signing = false
    @State private var preparing = false
    @State private var preview: ReportPreviewFile?
    @State private var errorText: String?
    private let hasFilter: Bool

    init(site: Site, visible: [Finding], onPreview: @escaping () -> Void = {}) {
        self.site = site
        self.visible = visible
        self.onPreview = onPreview
        let initial = ReportScope(site: site, visible: visible)
        hasFilter = initial.source == .visible
        _scope = State(initialValue: initial)
        _inspector = State(initialValue: site.inspector)
    }

    private var included: [Finding] { scope.selected(site: site, visible: visible) }
    private var trades: [String] {
        var names = Set(scope.pool(site: site, visible: visible).map(\.assignee))
        if case .only(let assignee) = scope.trade { names.insert(assignee) }
        return names.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }
    private var awaitingLogo: Bool { logoItem != nil }
    private var canPreview: Bool { !included.isEmpty && !preparing && !awaitingLogo }

    var body: some View {
        NavigationStack {
            let rows = included
            List {
                scopeControls(rows)
                branding
                Section {
                    Button { prepare(rows) } label: {
                        HStack {
                            if preparing { ProgressView() }
                            Label(preparing ? "Preparing report…" : "Preview PDF",
                                  systemImage: "doc.text.magnifyingglass")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(!canPreview)
                } footer: {
                    Text("Check the PDF and its recipient before sharing. A signature is used for one preview only.")
                }
                if !rows.isEmpty {
                    dataExports(rows)
                }
            }
            .navigationTitle("Export findings")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(preparing)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(preparing)
                }
            }
        }
        .interactiveDismissDisabled(preparing)
        .sheet(isPresented: $signing) {
            ReportSigner { strokes = $0 }
        }
        .sheet(item: $preview) { file in
            ReportPreview(file: file)
        }
        .onChange(of: scope) { _, _ in strokes = [] }
        .onChange(of: inspector) { _, _ in strokes = [] }
        .onChange(of: logo) { _, _ in strokes = [] }
        .task(id: logoItem) { await loadLogo() }
        .problem($errorText)
    }

    private func scopeControls(_ rows: [Finding]) -> some View {
        Section {
            Text(site.name).font(.headline)
            if hasFilter {
                Picker("Include", selection: $scope.source) {
                    Text("Current list").tag(ReportScope.Source.visible)
                    Text("Full project").tag(ReportScope.Source.project)
                }
                .pickerStyle(.segmented)
            }
            Picker("Assignee", selection: $scope.trade) {
                Text("Everyone").tag(ReportScope.Trade.all)
                ForEach(trades, id: \.self) { name in
                    Text(name.isEmpty ? "Unassigned" : name).tag(ReportScope.Trade.only(name))
                }
            }
            if rows.isEmpty {
                Label("The selection is empty.", systemImage: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
            } else {
                let completed = rows.filter { $0.status == .closed }.count
                HStack {
                    Text("\(rows.count) selected").font(.headline)
                    Spacer()
                    Text("\(rows.count - completed) active · \(completed) closed")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
                DisclosureGroup("Check selected findings") {
                    ForEach(rows) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.label + "   " + item.title).font(.subheadline.bold())
                            Text(item.location + " · " + (item.assignee.isEmpty ? "Unassigned" : item.assignee))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: { Text("Selection for all files") }
        footer: { Text("To send a trade its own report, choose that assignee here.") }
    }

    private var branding: some View {
        Section {
            TextField("Prepared by (optional)", text: $inspector.limited(48))
                .textContentType(.name)
            if awaitingLogo {
                HStack {
                    ProgressView("Preparing logo…")
                    Button("Cancel") { logoItem = nil }
                }
            } else {
                HStack {
                    if let logo, let image = UIImage(data: logo) {
                        Image(uiImage: image).resizable().scaledToFit().frame(width: 58, height: 40)
                    }
                    PhotosPicker(selection: $logoItem, matching: .images) {
                        Label(logo == nil ? "Add company logo" : "Change logo", systemImage: "photo")
                    }
                    Spacer()
                    if logo != nil {
                        Button("Remove", role: .destructive) { logo = nil }
                    }
                }.buttonStyle(.borderless)
            }
            if strokes.isEmpty {
                Button("Add inspector signature", systemImage: "signature") { signing = true }
                    .disabled(inspector.clean.isEmpty || !canPreview)
            } else {
                HStack {
                    ReportInk(lines: strokes).frame(width: 130, height: 44)
                    Spacer()
                    Button("Clear signature", role: .destructive) { strokes = [] }
                }
            }
        } header: { Text("PDF only") }
        footer: {
            Text(inspector.clean.isEmpty ? "Enter a name to add a signature." :
                    "The name and logo apply to this export session. Editing them or the selection clears the signature.")
        }
    }

    private func dataExports(_ rows: [Finding]) -> some View {
        Section {
            if !access.rights.unlocked && site.isDemo != true {
                Button { paywall = true } label: {
                    Label("Excel and CSV · Pro", systemImage: "tablecells")
                }.sheet(isPresented: $paywall) { ProPaywall(pitch: ProCatalog.spreadsheet) }
            } else {
            ShareLink(item: PunchWorkbook(site: site, scope: scope.label, rows: rows, folder: store.directory),
                      preview: SharePreview("PunchMark.xlsx")) {
                Label("Excel · \(rows.count) findings", systemImage: "tablecells")
            }
            ShareLink(item: RegisterFile(rows: rows), preview: SharePreview("PunchMark register.csv")) {
                Label("CSV · \(rows.count) findings", systemImage: "list.bullet.rectangle")
            }
            }
        } header: { Text("Spreadsheet exports") }
        footer: { Text("The selection above also applies to Excel and CSV. Neither includes your signature.") }
    }

    @MainActor private func loadLogo() async {
        guard let entry = logoItem else { return }
        do {
            guard let data = try await entry.loadTransferable(type: Data.self) else {
                throw ReportError.unreadableLogo
            }
            let reduced = try await Task.detached(priority: .userInitiated) {
                try ReportImage.logo(data)
            }.value
            guard !Task.isCancelled, entry == logoItem else { return }
            logo = reduced
        } catch {
            guard !Task.isCancelled, entry == logoItem else { return }
            errorText = error.localizedDescription
        }
        logoItem = nil
    }

    private func prepare(_ rows: [Finding]) {
        guard canPreview else { return }
        let pdf = InspectionPDF(site: site, scope: scope.label, rows: rows, folder: store.directory,
                                preparedBy: inspector.clean, logo: logo, signature: strokes)
        preparing = true
        strokes = []
        Task { @MainActor in
            defer { preparing = false }
            do {
                preview = try await Task.detached(priority: .userInitiated) {
                    try ReportPreviewFile(pdf)
                }.value
                onPreview()
            } catch { errorText = error.localizedDescription }
        }
    }
}

struct RegisterFile: Transferable {
    let rows: [Finding]
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in
            Data(("\u{FEFF}" + export.csv).utf8)
        }.suggestedFileName("PunchMark-register.csv")
    }

    static func cell(_ field: String) -> String {
        let first = field.clean.first
        let guardPrefix = first.map { "=+-@".contains($0) } == true ? "'" : ""
        return "\"" + guardPrefix + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    var csv: String {
        let header = ["ID", "Finding", "Location", "Assignee", "Status", "Priority", "Due date",
                      "Initial notes", "Follow-up", "Before photos", "After photos", "Created", "Updated",
                      "Last status change"]
        let formatter = ISO8601DateFormatter()
        let records: [[String]] = rows.map { item in
            let due = item.dueDate.map { ReportDates.day($0) } ?? ""
            let transition = item.lastTransition.map { formatter.string(from: $0) } ?? ""
            return [item.label, item.title, item.location, item.assignee, item.status.rawValue,
                    item.priority.rawValue, due, item.notes, item.response, String(item.before.count),
                    String(item.after.count), formatter.string(from: item.created), formatter.string(from: item.updated),
                    transition]
        }
        return ([header] + records).map { $0.map(Self.cell).joined(separator: ",") }.joined(separator: "\r\n")
    }
}
