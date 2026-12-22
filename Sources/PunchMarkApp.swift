import SwiftUI
import UIKit
import Combine
import ImageIO

@main
@MainActor
struct PunchMarkApp: App {
    @StateObject private var ledger = PunchMarkApp.makeLedger()

    private static func makeLedger() -> PunchLedger {
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains(where: { $0 == "--preview-return" || $0 == "--preview-limit" }) {
            let oneSite = ProcessInfo.processInfo.arguments.contains("--preview-limit")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let example = PunchLedger(directory: folder)
            let now = Date()
            var pier = Site(name: "West Pier")
            var loft = Site(name: "Park Lofts")
            do {
                for (index, title, room, trade) in [(2, "Repair chipped tile", "Lobby", "Stoneworks"),
                                                    (1, "Align cabinet doors", "Kitchen", "Joinery"),
                                                    (3, "Remove paint marks", "East stair", "Finishes")] {
                    let key = UUID()
                    let photo = UIImage(named: "Field\(index)-before")?.jpegData(compressionQuality: 0.82)
                    var item = Finding(title: title, location: room, assignee: trade,
                                       before: photo == nil ? [] : [key])
                    item.dueDate = Calendar.current.date(byAdding: .day, value: index == 2 ? -2 : 0, to: now)
                    if index == 1 {
                        if oneSite { continue }
                        item.priority = .urgent
                        try loft.put(item)
                        try example.save(loft, photos: photo.map { [key: $0] } ?? [:])
                    } else {
                        try pier.put(item)
                        try example.save(pier, photos: photo.map { [key: $0] } ?? [:])
                    }
                }
            } catch { assertionFailure("Could not prepare the simulator preview") }
            return example
        }
#endif
        return PunchLedger()
    }

    /// The free edition holds one project of your own. The sample never counts.
    nonisolated static let freeProjects = 1

    nonisolated static func reachedLimit(_ sites: [Site], unlocked: Bool) -> Bool {
        !unlocked && sites.filter { $0.isDemo != true }.count >= freeProjects
    }

    var body: some Scene {
        WindowGroup {
            ProHost {
                SiteList().environmentObject(ledger).tint(.steel)
                    .preferredColorScheme(.light)
            }
        }
    }
}

extension Color {
    static let steel = Color(red: 0.08, green: 0.16, blue: 0.22)
    static let signal = Color(red: 1, green: 0.73, blue: 0.20)
    static let paper = Color(red: 0.95, green: 0.96, blue: 0.96)
}

struct Marker: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(.caption, design: .monospaced).weight(.bold))
            .tracking(0.75)
    }
}

struct ActionBar: View {
    let label: String
    let symbol: String
    let perform: () -> Void
    var body: some View {
        Button(action: perform) {
            Label(label, systemImage: symbol)
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 15)
                .background(Color.signal, in: RoundedRectangle(cornerRadius: 13)).foregroundStyle(Color.steel)
        }
        .padding(.horizontal).padding(.vertical, 9).background(.regularMaterial)
    }
}

extension View {
    func problem(_ error: Binding<String?>) -> some View {
        alert("Couldn’t complete that action", isPresented: Binding(
            get: { error.wrappedValue != nil },
            set: { if !$0 { error.wrappedValue = nil } }
        )) { Button("OK", role: .cancel) {} } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}

struct SiteList: View {
    @EnvironmentObject private var store: PunchLedger
    @EnvironmentObject private var access: ProAccess
    @Environment(\.scenePhase) private var phase
    @State private var paywall = false
    @State private var draft: Site?
    @State private var quick: PunchStart?
    @State private var savedSite: UUID?
    @State private var trouble: String?
    @State private var path: [UUID] = []
    @State private var today = Date()
    @State private var search = ""
    @State private var showFollowUp = false
#if DEBUG && targetEnvironment(simulator)
    @State private var previewShown = false
#endif

    private var noProjects: Bool { !store.sites.contains { $0.isDemo != true } }
    private var limited: Bool { PunchMarkApp.reachedLimit(store.sites, unlocked: access.rights.unlocked) }

    // The bottom button already adds findings to the only free project.
    private func repeatsMainButton(_ site: Site) -> Bool {
        limited && site.isDemo != true && store.sites.filter { $0.isDemo != true }.count == 1
    }

    // With one free project, the main button keeps adding findings to it.
    private func primaryAction() {
        if limited, let site = store.sites.first(where: { $0.isDemo != true }) {
            quick = PunchStart(existing: site)
        } else {
            quick = PunchStart(newProjectIn: store.sites)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            // Keep the capture sheet attached when the first commit replaces
            // the welcome screen with the register during "Save & add next".
            ZStack {
                if store.locked {
                    ContentUnavailableView("Storage unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text(LedgerError.unreadable.localizedDescription))
                } else if noProjects {
                    welcome
                } else {
                    register
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) {
                if !store.locked {
                    ActionBar(label: noProjects ? "Log first finding" : (limited ? "Add finding" : "New project & finding"),
                              symbol: "plus", perform: primaryAction)
                }
            }
            .navigationTitle("PunchMark")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ProInfoButton(compact: true) }
                if !store.locked && !noProjects {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button(limited ? "New project · Pro" : "New project only", systemImage: "folder.badge.plus") {
                                if limited { paywall = true } else { draft = Site() }
                            }
                            Button("Open sample", systemImage: "book.pages", action: openDemo)
                        } label: { Label("Project options", systemImage: "ellipsis.circle") }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { ProjectPage(id: $0) }
            .navigationDestination(isPresented: $showFollowUp) { FollowUpPage() }
#if DEBUG && targetEnvironment(simulator)
            .task {
                if !previewShown && ProcessInfo.processInfo.arguments.contains("--preview-return") {
                    previewShown = true
                    showFollowUp = true
                }
            }
#endif
            .sheet(isPresented: $paywall) { ProPaywall(pitch: ProCatalog.secondProject) }
            .sheet(item: $draft) { site in
                SiteEditor(draft: site) { search = ""; path.append(site.id) }
            }
            .sheet(item: $quick, onDismiss: {
                if let id = savedSite, store.site(id) != nil {
                    search = ""
                    path.append(id)
                }
                savedSite = nil
            }) { start in
                FindingEditor(siteID: start.siteID, item: start.finding, newSite: start.newSite) { _ in
                    savedSite = start.siteID
                }
            }
            .onChange(of: phase) { _, state in if state == .active { today = Date() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Date() }
            .onAppear { today = Date() }
            .problem($trouble)
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Site walk", systemImage: "checklist").font(.subheadline.bold()).foregroundStyle(Color.signal)
                    Text("What needs fixing?").font(.largeTitle.bold())
                    Text("Pick a repair and a room. Add a photo if it helps.")
                        .foregroundStyle(.white.opacity(0.9))
                    Divider().overlay(.white.opacity(0.25))
                    Label("Your first save creates the project.", systemImage: "folder.badge.plus")
                        .font(.footnote.weight(.medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22).foregroundStyle(.white)
                .background(Color.steel, in: RoundedRectangle(cornerRadius: 22))

                Button(action: openDemo) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Explore a sample project").font(.headline)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                        }
                        HStack(spacing: 8) {
                            illustration("Field2-before", title: "Before")
                            illustration("Field2-after", title: "After")
                        }.accessibilityHidden(true)
                        Text("Follow the lobby tile from first photo to final report.")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    .multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
                Button("Set up a project only", systemImage: "folder.badge.plus") { draft = Site() }
                    .font(.subheadline.bold()).frame(minHeight: 44).frame(maxWidth: .infinity)
            }.frame(maxWidth: 600).padding()
        }
    }

    private func illustration(_ asset: String, title: String) -> some View {
        Color.paper.aspectRatio(1.55, contentMode: .fit)
            .overlay { Image(asset).resizable().scaledToFill() }
            .overlay(alignment: .bottomLeading) {
                Text(title).font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.steel, in: Capsule()).padding(7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var register: some View {
        let all = ProjectWork.ordered(store.sites, now: today)
        let found = all.filter { row in
            search.clean.isEmpty || [row.site.name, row.site.client, row.site.inspector].contains {
                $0.localizedCaseInsensitiveContains(search.clean)
            }
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 13) {
                if all.count >= 4 || !search.isEmpty {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Project, client or inspector", text: $search)
                        if !search.isEmpty {
                            Button { search = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }.accessibilityLabel("Clear search")
                        }
                    }.padding(.horizontal, 13).frame(minHeight: 48)
                        .background(.white, in: RoundedRectangle(cornerRadius: 13))
                }
                if found.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    HStack {
                        Marker("Projects · \(found.count)").foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        if search.clean.isEmpty {
                            let count = all.reduce(0) { $0 + $1.site.openCount }
                            if count > 0 {
                                Button { showFollowUp = true } label: {
                                    Label("Follow-up (\(count))", systemImage: "checklist")
                                        .font(.subheadline.bold())
                                        .padding(.horizontal, 13).frame(minHeight: 44)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 13))
                                }
                                .accessibilityHint("Review open findings across all projects.")
                            }
                        }
                    }
                    ForEach(found) { row in
                        projectCard(row, featured: row.id == found.first?.id)
                    }
                    if limited && search.isEmpty {
                        ProLimitRow(title: "Add another project",
                                    detail: "Your first project is free, with unlimited findings and PDF reports.") {
                            paywall = true
                        }
                    }
                }
            }.frame(maxWidth: 620).padding()
        }.scrollDismissesKeyboard(.interactively)
    }

    private func projectCard(_ row: ProjectWork, featured: Bool) -> some View {
        let site = row.site
        let dark = featured && site.openCount > 0
        let tint: Color = dark ? .white : .steel
        let accent: Color = dark ? .signal : .steel
        return VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: site.id) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        if row.late > 0 {
                            Label("\(row.late) overdue", systemImage: "calendar.badge.clock")
                                .foregroundStyle(dark ? Color.signal : Color.red)
                        } else if row.urgent > 0 {
                            Label("\(row.urgent) urgent", systemImage: "exclamationmark.circle").foregroundStyle(accent)
                        } else {
                            Text(site.findings.isEmpty ? "Ready to start" : (row.first == nil ? "All closed" : "In progress"))
                        }
                        Spacer()
                        Text(site.updated, style: .date)
                    }.font(.caption.bold())
                    Text(site.name).font(.title2.bold())
                    if !site.client.clean.isEmpty { Text(site.client).font(.subheadline) }
                    if !site.findings.isEmpty {
                        ProgressView(value: site.fraction).tint(dark ? Color.signal : Color.teal)
                        Text("\(site.openCount) active · \(site.closedCount) closed").font(.subheadline)
                    }
                    Label("Open project", systemImage: "arrow.up.right").font(.subheadline.bold())
                        .foregroundStyle(accent)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let item = row.first, featured {
                Button { quick = PunchStart(existing: site, finding: item) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Check \(item.label) · \(item.location)").font(.footnote).foregroundStyle(accent)
                            Text(item.title).font(.headline).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .padding(13).background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
            if !repeatsMainButton(site) {
                Button { quick = PunchStart(existing: site) } label: {
                    Label(site.findings.isEmpty ? "Add first finding" : "Add finding", systemImage: "plus")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(Color.steel)
                        .background(dark ? Color.signal : Color.paper, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain).accessibilityLabel("Add finding to \(site.name)")
            }
        }
        .foregroundStyle(tint).multilineTextAlignment(.leading).padding(17)
        .background(dark ? Color.steel : Color.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private func openDemo() {
        if let example = store.sites.first(where: { $0.isDemo == true }) {
            path.append(example.id)
            return
        }
        do {
            var site = try Site.sample()
            var photos: [UUID: Data] = [:]
            for index in site.findings.indices {
                let number = site.findings[index].number
                for stage in ["before", "after"] {
                    if stage == "after" && site.findings[index].status != .closed { continue }
                    guard let data = UIImage(named: "Field\(number)-\(stage)")?.jpegData(compressionQuality: 0.88) else { continue }
                    let key = UUID()
                    photos[key] = data
                    if stage == "before" { site.findings[index].before = [key] }
                    else { site.findings[index].after = [key] }
                }
            }
            try store.save(site, photos: photos)
            path.append(site.id)
        } catch { trouble = error.localizedDescription }
    }
}

private struct FollowUpPage: View {
    @EnvironmentObject private var ledger: PunchLedger
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selected: FollowUpItem?
    @State private var now = Date()

    var body: some View {
        let sections = FollowUpItem.sections(in: ledger.sites, search: search, now: now)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(FollowUpItem.Group.allCases, id: \.self) { group in
                    if let rows = sections[group] {
                        Marker("\(group.rawValue) · \(rows.count)")
                            .foregroundStyle(group == .late ? Color.red : Color.steel)
                            .padding(.top, 6).accessibilityAddTraits(.isHeader)
                        ForEach(rows) { row in
                            Button { selected = row } label: {
                                FindingRow(item: row.item, siteName: row.siteName)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Review the repair and add a follow-up photo or note.")
                        }
                    }
                }
            }.frame(maxWidth: 620).padding()
        }
        .overlay {
            if sections.isEmpty {
                if search.clean.isEmpty {
                    ContentUnavailableView {
                        Label("All caught up", systemImage: "checkmark.circle")
                    } description: {
                        Text("No open findings across your projects.")
                    } actions: {
                        Button("Back to projects") { dismiss() }.frame(minHeight: 44)
                    }
                } else { ContentUnavailableView.search(text: search) }
            }
        }
        .background(Color.paper)
        .navigationTitle("Follow-up")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Project, room, trade or #")
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $selected, onDismiss: { now = Date() }) { row in
            FindingEditor(siteID: row.siteID, item: row.item) { _ in now = Date() }
        }
        .onChange(of: phase) { _, state in if state == .active { now = Date() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = Date() }
    }
}

struct SiteEditor: View {
    @EnvironmentObject private var store: PunchLedger
    @Environment(\.dismiss) private var dismiss
    @State var draft: Site
    var onSave: () -> Void = {}
    @State private var trouble: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Project") {
                    TextField("Site name", text: $draft.name.limited(60))
                    TextField("Client (optional)", text: $draft.client.limited(60))
                    TextField("Inspector (optional)", text: $draft.inspector.limited(48))
                }
                Text("These details appear in the exported report. Projects stay on this device until you share them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(store.site(draft.id) == nil ? "New project" : "Edit project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            draft.name = draft.name.clean
                            draft.client = draft.client.clean
                            draft.inspector = draft.inspector.clean
                            draft.updated = Date()
                            try store.save(draft)
                            dismiss()
                            onSave()
                        } catch { trouble = error.localizedDescription }
                    }.disabled(draft.name.clean.isEmpty)
                }
            }.problem($trouble)
        }
    }
}

extension Binding where Value == String {
    func limited(_ count: Int) -> Binding<String> {
        Binding(get: { self.wrappedValue }, set: { self.wrappedValue = String($0.prefix(count)) })
    }
}

struct ProjectPage: View {
    @EnvironmentObject private var store: PunchLedger
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var query = WalkFilter()
    @State private var editProject = false
    @State private var draft: Finding?
    @State private var remove = false
    @State private var recheck = false
    @State private var report = false
    @State private var sawReport = false
    @State private var offerReady = false
    @State private var tradeBriefs = false
    @State private var trouble: String?
    @State private var now = Date()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if let site = store.site(id) {
            let items = query.results(in: site, now: now)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    WalkHeader(site: site, now: now, query: $query, onStart: { recheck = true })
                    if site.findings.contains(where: { $0.status != .closed && !$0.assignee.clean.isEmpty }) {
                        Button { tradeBriefs = true } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 9) {
                                    Image(systemName: "person.2")
                                    Text("Trade briefs").font(.subheadline.bold())
                                    Marker("Pro").padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Color.signal, in: Capsule())
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.bold())
                                }
                                Text("Share each crew’s open items separately.")
                                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                            .padding(.horizontal, 15).padding(.vertical, 12)
                            .background(.white, in: RoundedRectangle(cornerRadius: 13))
                        }
                        .accessibilityHint("Preview and share separate lists of active work for each trade in this project.")
                    }
                    if !site.findings.isEmpty { controls(site, count: items.count) }
                    if items.isEmpty { empty(site) }
                    ForEach(items) { issue in
                        Button { draft = issue } label: {
                            FindingRow(item: issue)
                        }.buttonStyle(.plain)
                        .contextMenu {
                            Button("Edit finding", systemImage: "pencil") { draft = issue }
                            Button("Show this trade", systemImage: "person") { query.assignee = issue.assignee }
                            Button("Add in this room", systemImage: "plus") {
                                draft = Finding(location: issue.location, assignee: issue.assignee)
                            }
                        }
                    }
                }.padding()
            }
            .background(Color.paper)
            .searchable(text: $query.search, prompt: "Room, team or item number")
            .navigationTitle("Punch list")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                ActionBar(label: "Add finding", symbol: "plus") {
                    draft = Finding(assignee: query.assignee ?? "")
                }
                .proFirstOffer(ready: $offerReady, pitch: ProCatalog.firstReport)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Report", systemImage: "square.and.arrow.up") { report = true }
                        .disabled(items.isEmpty)
                    Menu {
                        if site.findings.contains(where: { $0.status != .closed && !$0.assignee.clean.isEmpty }) {
                            Button("Trade briefs · Pro", systemImage: "person.2") { tradeBriefs = true }
                        }
                        Button("Edit project", systemImage: "pencil") { editProject = true }
                        Button(site.walkStarted == nil ? "Start recheck" : "Start next recheck", systemImage: "arrow.clockwise") { recheck = true }
                        Button("Delete project", systemImage: "trash", role: .destructive) { remove = true }
                    } label: { Label("Project options", systemImage: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: $editProject) { SiteEditor(draft: site) }
            .sheet(item: $draft, onDismiss: {
                now = Date()
            }) { issue in
                FindingEditor(siteID: id, item: issue) { saved in
                    now = Date()
                    if issue.number == 0, let latest = store.site(id), !query.matches(saved, in: latest, now: now) {
                        query = WalkFilter()
                    }
                }
            }
            .sheet(isPresented: $report, onDismiss: {
                // A finished PDF of the person's own project earns the one offer.
                if sawReport && site.isDemo != true { offerReady = true }
                sawReport = false
            }) { ReportPanel(site: site, visible: items) { sawReport = true } }
            .sheet(isPresented: $tradeBriefs) {
                ProGate(pitch: ProCatalog.briefs) {
                    TradeBriefsView(site: site, now: now) {
                        query = WalkFilter(scope: .active, assignee: "")
                        tradeBriefs = false
                    }
                }
            }
            .confirmationDialog("Delete the project, all findings and photos?", isPresented: $remove,
                                titleVisibility: .visible) {
                Button("Delete project", role: .destructive) {
                    do { try store.remove(id); dismiss() } catch { trouble = error.localizedDescription }
                }
            }
            .confirmationDialog("Start a new site walk?", isPresented: $recheck, titleVisibility: .visible) {
                Button("Start recheck") {
                    do {
                        var latest = store.site(id) ?? site
                        let start = Date()
                        latest.beginWalk(now: start)
                        try store.save(latest)
                        now = start
                        query.scope = .active
                    } catch { trouble = error.localizedDescription }
                }
            } message: {
                Text("Keep all findings and their history. This walk will show only items added or edited from now on. Save any previous walk report first.")
            }
            .onChange(of: phase) { _, phase in if phase == .active { now = Date() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = Date() }
            .onAppear { now = Date() }
            .problem($trouble)
        }
    }

    @ViewBuilder
    private func empty(_ site: Site) -> some View {
        if site.findings.isEmpty {
            ContentUnavailableView("Ready to walk", systemImage: "checklist",
                                   description: Text("Add a finding. Return to it after the repair to record the result."))
        } else {
            ContentUnavailableView {
                Label(query.scope == .changes ? "No changes here yet" : "No matching findings", systemImage: "list.bullet")
            } description: {
                Text("Try a different filter, or return to the full register.")
            } actions: {
                Button("Show all findings") { query = WalkFilter() }
            }
        }
    }

    @ViewBuilder
    private func controls(_ site: Site, count: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(WalkScope.allCases.filter { $0 != .changes || site.walkStarted != nil }) { category in
                    Button {
                        query.scope = category
                    } label: {
                        Text(category.rawValue).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 13).frame(minHeight: 40)
                            .background(query.scope == category ? Color.steel : Color.white, in: Capsule())
                            .foregroundStyle(query.scope == category ? Color.white : Color.steel)
                    }.accessibilityAddTraits(query.scope == category ? .isSelected : [])
                }
            }
        }
        HStack(spacing: 8) {
            Menu {
                Button("All trades") { query.assignee = nil }
                ForEach(site.assignees, id: \.self) { name in
                    Button(name.isEmpty ? "Unassigned" : name) { query.assignee = name }
                }
            } label: {
                Label(query.assignee.map { $0.isEmpty ? "Unassigned" : $0 } ?? "All trades", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.medium)).lineLimit(1)
            }
            if query.hasRestrictions {
                Button("Clear filters", systemImage: "xmark.circle.fill") { query = WalkFilter() }
                    .labelStyle(.iconOnly).foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            Text("\(count) shown").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Menu {
                Picker("Sort", selection: $query.urgentFirst) {
                    Text("Overdue and urgent first").tag(true)
                    Text("Number order").tag(false)
                }
            } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 34,height: 36) }
                .accessibilityLabel("Sort findings")
        }
    }
}

private struct WalkHeader: View {
    let site: Site
    let now: Date
    @Binding var query: WalkFilter
    let onStart: () -> Void

    var body: some View {
        let scopedItems = site.findings.filter { (query.assignee == nil || $0.assignee == query.assignee) && $0.matches(query.search) }
        let late = scopedItems.filter { $0.overdue(at: now) }.count
        let changed = site.visitRows.filter { (query.assignee == nil || $0.assignee == query.assignee) && $0.matches(query.search) }.count
        VStack(alignment: .leading, spacing: 13) {
            Marker(site.isDemo == true ? "Demo / Illustrated examples" : (site.client.isEmpty ? "Inspection" : site.client))
                .foregroundStyle(Color.signal)
            Text(site.name).font(.title2.bold())
            HStack {
                Text("\(site.openCount) active").bold()
                Spacer()
                Text("\(site.closedCount) of \(site.findings.count) closed")
            }.font(.subheadline)
            ProgressView(value: site.fraction).tint(.signal)
            if !site.findings.isEmpty {
                Divider().overlay(.white.opacity(0.17))
                HStack {
                    Button {
                        query.scope = .late
                    } label: {
                        Label("\(late) overdue", systemImage: "calendar.badge.clock")
                            .foregroundStyle(late == 0 ? Color.white : Color.signal)
                    }
                    Spacer()
                    if site.walkStarted != nil {
                        Button {
                            query.scope = .changes
                        } label: {
                            Label("\(changed) this walk", systemImage: "list.bullet.rectangle")
                        }
                    } else {
                        Button(action: onStart) { Label("Start recheck", systemImage: "arrow.clockwise") }
                    }
                }.font(.subheadline.weight(.semibold)).tint(.white)
                if let start = site.walkStarted {
                    Text("Walk started \(start.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .padding(19).foregroundStyle(.white)
        .background(Color.steel, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct FindingRow: View {
    @EnvironmentObject private var store: PunchLedger
    let item: Finding
    var siteName: String? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if let key = item.after.first ?? item.before.first {
                    RegisterThumbnail(url: store.file(key))
                } else {
                    Image(systemName: item.status == .closed ? "checkmark.seal" : "camera")
                        .font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 70, height: 82).background(Color.paper)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                if let siteName {
                    Text(siteName).font(.subheadline.bold()).foregroundStyle(Color.steel)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 7) {
                    Marker(item.label)
                    Circle().fill(item.status == .closed ? Color.teal : .signal).frame(width: 7, height: 7)
                    Text(item.status.rawValue).font(.caption.bold())
                }
                Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                Text([item.location, item.assignee].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                if item.status != .closed {
                    HStack(spacing: 7) {
                        if item.priority != .normal {
                            Text(item.priority.rawValue)
                                .fontWeight(.bold)
                                .foregroundStyle(item.priority == .urgent ? Color.red : Color.steel)
                        }
                        if let date = item.dueDate {
                            let late = item.overdue(at: Date())
                            Text((late ? "Late · " : "Due ") + date.formatted(.dateTime.month(.abbreviated).day()))
                                .foregroundStyle(late ? Color.red : Color.secondary)
                        }
                    }.font(.caption)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct RegisterThumbnail: View {
    let url: URL
    @State private var thumb: UIImage?

    var body: some View {
        Group {
            if let thumb { Image(uiImage: thumb).resizable().scaledToFill() }
            else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .task(id: url) {
            thumb = nil
            let path = url
            let data = await Task.detached(priority: .utility) { () -> Data? in
                guard let file = CGImageSourceCreateWithURL(path as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 330]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary) else { return nil }
                return UIImage(cgImage: cg).jpegData(compressionQuality: 0.88)
            }.value
            if !Task.isCancelled, let data { thumb = UIImage(data: data) }
        }
    }
}
