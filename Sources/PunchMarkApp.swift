import SwiftUI
import UIKit
import Combine
import ImageIO

@main
@MainActor
struct PunchMarkApp: App {
    @StateObject private var ledger = PunchLedger()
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
    @State private var draft: Site?
    @State private var trouble: String?
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.locked {
                    ContentUnavailableView("Storage unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text(LedgerError.unreadable.localizedDescription))
                } else if store.sites.isEmpty {
                    VStack(spacing: 20) {
                        Spacer()
                        Image(systemName: "viewfinder.circle.fill")
                            .font(.system(size: 94, weight: .medium)).foregroundStyle(Color.signal, Color.steel)
                        Marker("01  /  Site inspections").foregroundStyle(.secondary)
                        Text("Your first site walk").font(.title.bold())
                        Text("Add a photo and a location. When the repair is done, capture the result and share a report.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Spacer()
                        VStack(spacing: 5) {
                            Button("Explore a sample project") { openDemo() }
                                .font(.headline).frame(minHeight: 44)
                            Text("Try a recheck on the chipped tile in the lobby.")
                                .font(.footnote).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }.padding(.bottom)
                    }.padding(.horizontal, 30)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            Marker("Project register  /  \(store.sites.count)").foregroundStyle(.secondary)
                            ForEach(store.sites) { site in
                                NavigationLink(value: site.id) {
                                    VStack(alignment: .leading, spacing: 13) {
                                        HStack {
                                            Marker(site.client.isEmpty ? "Project" : site.client)
                                            Spacer()
                                            Image(systemName: "arrow.up.right")
                                        }.foregroundStyle(.secondary)
                                        Text(site.name).font(.title2.bold()).multilineTextAlignment(.leading)
                                        ProgressView(value: site.fraction).tint(.teal)
                                        HStack {
                                            Text("\(site.openCount) active").bold()
                                            Text("· \(site.closedCount) closed")
                                            Spacer()
                                            Text(site.updated, style: .date).foregroundStyle(.secondary)
                                        }.font(.subheadline)
                                    }.padding(19).background(.white, in: RoundedRectangle(cornerRadius: 16))
                                }.buttonStyle(.plain)
                            }
                        }.padding()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) {
                if !store.locked {
                    ActionBar(label: "New project", symbol: "plus") { draft = Site() }
                }
            }
            .navigationTitle("PunchMark")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ProInfoButton(compact: true) }
                if !store.locked && !store.sites.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Open sample", systemImage: "book.pages", action: openDemo)
                    }
                }
            }
            .navigationDestination(for: UUID.self) { ProjectPage(id: $0) }
            .sheet(item: $draft) { site in
                SiteEditor(draft: site) { path.append(site.id) }
            }
            .problem($trouble)
        }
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
                    if site.openCount > 0 {
                        Button { tradeBriefs = true } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "person.2")
                                Text("Trade briefs").font(.subheadline.bold())
                                Marker("Pro").padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Color.signal, in: Capsule())
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                            .padding(.horizontal, 15).frame(minHeight: 46)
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
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Report", systemImage: "square.and.arrow.up") { report = true }
                        .disabled(items.isEmpty)
                    Menu {
                        Button("Trade briefs · Pro", systemImage: "person.2") { tradeBriefs = true }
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
                FindingEditor(siteID: id, item: issue) { now = Date() }
            }
            .sheet(isPresented: $report) { ReportPanel(site: site, visible: items) }
            .sheet(isPresented: $tradeBriefs) {
                ProGate {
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
