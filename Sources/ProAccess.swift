import Foundation
import Combine
import UIKit
import StoreKit
import SwiftUI

/// The app never persists a boolean entitlement. Only a verified StoreKit
/// transaction for this specific non-consumable can grant access.
struct ProRights {
    struct Receipt {
        let productID: String
        let nonConsumable: Bool
        let revoked: Bool
    }
    let expectedID: String
    private(set) var unlocked = false
    private(set) var checked = false
    private(set) var generation = 0
    private(set) var awaitingApproval = false

    // A pending request carries no entitlement. StoreKit can deliver approval
    // while this sheet is offscreen. An empty snapshot is not a rejection.
    mutating func markPending() {
        if checked && !unlocked { awaitingApproval = true }
    }

    mutating func acknowledgeDecline() {
        awaitingApproval = false
    }

    mutating func beginRefresh() -> Int {
        generation += 1
        return generation
    }

    func accepts(_ receipt: Receipt) -> Bool {
        receipt.productID == expectedID && receipt.nonConsumable
    }

    mutating func complete(_ snapshot: [Receipt], request: Int) {
        guard request == generation else { return }
        unlocked = snapshot.contains { accepts($0) && !$0.revoked }
        if unlocked { awaitingApproval = false }
        checked = true
    }

    @discardableResult
    mutating func consume(_ receipt: Receipt?) -> Bool {
        guard let receipt, accepts(receipt) else { return false }
        generation += 1
        checked = true
        awaitingApproval = false
        unlocked = !receipt.revoked
        return true
    }

    var allowsPurchase: Bool { checked && !unlocked && !awaitingApproval }
}

/// An in-memory pause after an offer or transaction, including cancellation.
/// Never uses the price, purchase result or user feedback to decide whom to ask.
struct ReviewQuietTime {
    private(set) var lastOffer: Date?

    mutating func pause(at time: Date) {
        lastOffer = time
    }

    func allowsReview(at time: Date, pending: Bool) -> Bool {
        guard !pending else { return false }
        guard let lastOffer else { return true }
        return time.timeIntervalSince(lastOffer) >= 15 * 60
    }
}

@MainActor
final class ProAccess: ObservableObject {
    enum Action { case idle, loading, buying, restoring }
    enum Notice { case noPrice, unverified, unavailable, noPurchase, cancelled, restored, revoked }
    @Published private(set) var rights = ProRights(expectedID: ProCatalog.id)
    @Published private(set) var action = Action.idle
    @Published private(set) var notice: Notice?
    @Published private(set) var product: Product?
    private var listener: Task<Void, Never>?
    private var reviewQuietTime = ReviewQuietTime()

    func pauseReviews() {
        reviewQuietTime.pause(at: Date())
        ReviewMilestone.cancel.send(())
    }

    var canRequestReview: Bool {
        !busy && reviewQuietTime.allowsReview(at: Date(), pending: rights.awaitingApproval)
    }

    init() {
        listener = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard !Task.isCancelled else { return }
                await self?.deliver(result)
            }
        }
    }

    deinit { listener?.cancel() }

    private static func receipt(_ t: StoreKit.Transaction) -> ProRights.Receipt {
        .init(productID: t.productID, nonConsumable: t.productType == .nonConsumable,
              revoked: t.revocationDate != nil)
    }

    func refresh() async {
        let request = rights.beginRefresh()
        var snapshot: [ProRights.Receipt] = []
        var invalid = false
        for await result in StoreKit.Transaction.currentEntitlements {
            guard !Task.isCancelled else { return }
            switch result {
            case .verified(let transaction): snapshot.append(Self.receipt(transaction))
            case .unverified(let transaction, _):
                if transaction.productID == ProCatalog.id { invalid = true }
            }
        }
        guard !Task.isCancelled, request == rights.generation else { return }
        let hadAccess = rights.unlocked
        rights.complete(snapshot, request: request)
        if rights.unlocked { notice = nil }
        else if invalid { notice = .unverified }
        else if hadAccess { notice = .revoked }
        else if notice == .unverified { notice = nil }
    }

    private func deliver(_ result: VerificationResult<StoreKit.Transaction>) async {
        switch result {
        case .verified(let transaction):
            guard rights.consume(Self.receipt(transaction)) else { return }
            pauseReviews()
            notice = rights.unlocked ? nil : .revoked
            await transaction.finish()
        case .unverified(let transaction, _):
            if transaction.productID == ProCatalog.id { notice = .unverified }
        }
    }

    var busy: Bool { action != .idle }
    var canBuy: Bool {
        rights.allowsPurchase && product != nil && !busy && notice != .unverified
    }

    func loadPrice() async {
        guard !busy, !rights.unlocked, !rights.awaitingApproval else { return }
        action = .loading
        defer { action = .idle }
        if notice != .unverified && notice != .revoked { notice = nil }
        do {
            let products = try await Product.products(for: [ProCatalog.id])
            product = products.first { $0.id == ProCatalog.id && $0.type == .nonConsumable }
            if product == nil && notice == nil { notice = .noPrice }
        } catch {
            product = nil
            if notice == nil { notice = .noPrice }
        }
    }

    func buy() async {
        guard canBuy, let product else { return }
        pauseReviews()
        action = .buying
        notice = nil
        defer { action = .idle }
        do {
            switch try await product.purchase() {
            case .success(let result): await deliver(result)
            case .pending: rights.markPending()
            case .userCancelled: notice = .cancelled
            @unknown default: notice = .unavailable
            }
        } catch { notice = .unavailable }
    }

    // Called only by the explicit restore button. AppStore.sync can show a sign-in prompt.
    func restore() async {
        guard !busy else { return }
        pauseReviews()
        action = .restoring
        notice = nil
        defer { action = .idle }
        do {
            try await AppStore.sync()
            await refresh()
            if rights.unlocked { notice = .restored }
            else if notice == nil && !rights.awaitingApproval { notice = .noPurchase }
        } catch { notice = .unavailable }
    }

    func acknowledgeDecline() async {
        guard rights.awaitingApproval, !busy else { return }
        action = .loading
        await refresh()
        action = .idle
        guard !Task.isCancelled, rights.awaitingApproval, !rights.unlocked else { return }
        rights.acknowledgeDecline()
        await loadPrice()
    }

    func status(_ es: Bool) -> String? {
        switch action {
        case .loading: return es ? "Buscando el precio…" : "Getting the App Store price…"
        case .buying: return es ? "Esperando a Apple…" : "Waiting for Apple…"
        case .restoring: return es ? "Restaurando compras…" : "Restoring purchases…"
        case .idle: break
        }
        if rights.awaitingApproval && notice == nil {
            return es ? "Esperando aprobación. Puedes seguir gratis. Pro se activará al recibir la confirmación." :
                        "Waiting for approval. Keep using the free tools. Pro will unlock when Apple confirms."
        }
        switch notice {
        case .noPrice: return es ? "Precio no disponible. Inténtalo otra vez." : "Price unavailable. Try again later."
        case .unverified: return es ? "No se pudo verificar la compra." : "This purchase couldn’t be verified."
        case .unavailable: return es ? "No se pudo conectar con Apple. Vuelve a intentarlo." : "Couldn’t complete the request with Apple. Try again."
        case .noPurchase: return es ? "No hay compras para restaurar con esta cuenta." : "No purchase found for this Apple Account."
        case .cancelled: return es ? "Compra cancelada." : "Purchase cancelled."
        case .restored: return es ? "Compra restaurada." : "Purchase restored."
        case .revoked: return es ? "El acceso Pro ya no está activo." : "Pro access is no longer active."
        case nil: return nil
        }
    }
}

/// Only task completions count. No scores, ratings, user content or receipt data.
struct ReviewHistory: Codable, Equatable {
    private(set) var firstUse: Date?
    private(set) var lastUse: Date?
    private(set) var completions = 0
    private(set) var lastVersion: String?
    private(set) var attempts: [Date] = []

    @discardableResult
    mutating func complete(at now: Date) -> Bool {
        if let lastUse, now.timeIntervalSince(lastUse) < 30 { return false }
        if firstUse == nil { firstUse = now }
        lastUse = now
        completions = min(4, completions + 1)
        return true
    }

    mutating func addSession(_ times: [Date], ending now: Date) -> Bool {
        var changed = false
        for time in times.sorted() where time <= now {
            if complete(at: time) { changed = true }
        }
        return changed
    }

    func eligible(version: String, at now: Date) -> Bool {
        guard !version.isEmpty, lastVersion != version, completions >= 4,
              let firstUse, now.timeIntervalSince(firstUse) >= 86_400 else { return false }
        if let previous = attempts.last, now.timeIntervalSince(previous) < 120 * 86_400 { return false }
        return attempts.filter { now.timeIntervalSince($0) < 365 * 86_400 }.count < 3
    }

    mutating func requested(version: String, at now: Date) {
        lastVersion = version
        attempts = attempts.filter { now.timeIntervalSince($0) < 365 * 86_400 } + [now]
        completions = 0
    }
}

@MainActor
enum ReviewMilestone {
    private static let key = "app.review.history.v1"
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let candidate = PassthroughSubject<Date, Never>()
    static let cancel = PassthroughSubject<Void, Never>()
    private static var history: ReviewHistory {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let value = try? JSONDecoder().decode(ReviewHistory.self, from: data) else {
                return ReviewHistory()
            }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    static func record() {
        record(completions: [Date()])
    }

    // Count work at its original time. Offer a review only after the user
    // leaves a lesson or finishes saving, never over the results sheet.
    static func record(completions: [Date]) {
        guard !completions.isEmpty else { return }
        cancel.send(())
        var value = history
        let now = Date()
        guard value.addSession(completions, ending: now) else { return }
        history = value
        if value.eligible(version: version, at: now) { candidate.send(now) }
    }

    static func claim(_ event: Date) -> Bool {
        var value = history
        let now = Date()
        guard let latest = value.lastUse, latest <= event, (0..<6).contains(now.timeIntervalSince(event)),
              value.eligible(version: version, at: now) else { return false }
        value.requested(version: version, at: now)
        history = value
        return true
    }
}

@MainActor
private struct ReviewOpportunity: ViewModifier {
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var store: ProAccess
    @State private var event: Date?
    @State private var lastActive = Date()
    @State private var keyboard = false

    func body(content: Content) -> some View {
        content
            .onReceive(ReviewMilestone.candidate) { event = $0 }
            .onReceive(ReviewMilestone.cancel) { _ in event = nil }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboard = true
                event = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                keyboard = false
            }
            .onChange(of: phase) { _, next in
                event = nil
                if next == .active { lastActive = Date() }
            }
            .onChange(of: store.busy) { _, busy in if busy { event = nil } }
            .task(id: event) { @MainActor in
                guard let pending = event, pending.timeIntervalSince(lastActive) > 15 else { return }
                do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
                guard !Task.isCancelled, pending == event, phase == .active, !keyboard,
                      store.canRequestReview,
                      let scene = UIApplication.shared.connectedScenes
                        .compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
                      let root = scene.keyWindow?.rootViewController, root.presentedViewController == nil,
                      ReviewMilestone.claim(pending) else { return }
                requestReview()
            }
    }
}

@MainActor
struct ProHost<Content: View>: View {
    @StateObject private var store = ProAccess()
    @Environment(\.scenePhase) private var phase
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    @ViewBuilder private var root: some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--preview-pro") {
            ProOffer(es: false)
        } else {
            content
        }
        #else
        content
        #endif
    }

    var body: some View {
        root.modifier(ReviewOpportunity()).environmentObject(store)
            .task { await store.refresh() }
            .onChange(of: phase) { _, next in
                if next == .active && store.action != .restoring { Task { await store.refresh() } }
            }
    }
}

struct ProGate<Content: View>: View {
    @EnvironmentObject private var store: ProAccess
    private let spanish: Bool
    private let pitch: ProPitch?
    private let feature: () -> Content
    init(spanish: Bool = false, pitch: ProPitch? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spanish = spanish
        self.pitch = pitch
        feature = content
    }
    var body: some View {
        if store.rights.unlocked { feature() }
        else if !store.rights.checked {
            ProgressView(spanish ? "Comprobando acceso…" : "Checking access…")
                .task { await store.refresh() }
        } else { ProOffer(es: spanish, pitch: pitch) }
    }
}

/// Why the offer opened. The headline answers the action the person just took.
struct ProPitch: Equatable {
    let headline: String
    let lead: String
}

/// One offer after the first real result. It never blocks the free path, and it
/// waits until the price is loaded and nothing else is on screen.
struct ProFirstOffer: ViewModifier {
    static let key = "pro.first.offer.v1"
    @EnvironmentObject private var store: ProAccess
    @Environment(\.scenePhase) private var phase
    @AppStorage(ProFirstOffer.key) private var seen = false
    @State private var showing = false
    @Binding var ready: Bool
    let spanish: Bool
    let pitch: ProPitch?

    static func allowed(seen: Bool, checked: Bool, unlocked: Bool, waiting: Bool, priced: Bool) -> Bool {
        !seen && checked && !unlocked && !waiting && priced
    }

    private var idle: Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let root = scene?.keyWindow?.rootViewController else { return false }
        return root.presentedViewController == nil
    }

    func body(content: Content) -> some View {
        content
            .task(id: ready) { @MainActor in
                guard ready else { return }
                if store.product == nil { await store.loadPrice() }
                // Leave the result on screen first.
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                let open = phase == .active && idle && Self.allowed(
                    seen: seen, checked: store.rights.checked, unlocked: store.rights.unlocked,
                    waiting: store.rights.awaitingApproval, priced: store.product != nil)
                if open {
                    seen = true
                    showing = true
                }
                ready = false
            }
            .sheet(isPresented: $showing) { ProPaywall(spanish: spanish, pitch: pitch) }
    }
}

extension View {
    func proFirstOffer(ready: Binding<Bool>, spanish: Bool = false, pitch: ProPitch? = nil) -> some View {
        modifier(ProFirstOffer(ready: ready, spanish: spanish, pitch: pitch))
    }
}

/// A direct route to the offer from a limit or a locked action. It closes as
/// soon as StoreKit confirms access, so the person lands back on their task.
struct ProPaywall: View {
    var spanish = false
    var pitch: ProPitch?
    @EnvironmentObject private var store: ProAccess
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ProOffer(es: spanish, pitch: pitch)
            .onChange(of: store.rights.unlocked) { _, unlocked in if unlocked { dismiss() } }
    }
}

/// The same locked row in every place that names a Pro limit.
struct ProLimitRow: View {
    let title: String
    let detail: String
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "lock.open").font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.bold())
                    Text(detail).font(.footnote).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text("Pro").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(ProCatalog.accent, in: Capsule())
            }
            .multilineTextAlignment(.leading).foregroundStyle(ProCatalog.ink)
            .padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("pro.limit")
    }
}

private struct ProRestore: View {
    @EnvironmentObject private var store: ProAccess
    let es: Bool
    var body: some View {
        VStack(spacing: 7) {
            if let status = store.status(es) {
                Text(status).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button(es ? "Restaurar compras" : "Restore purchases") {
                Task { await store.restore() }
            }.frame(minHeight: 44).disabled(store.busy)
        }
    }
}

private struct ProOffer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: ProAccess
    let es: Bool
    var pitch: ProPitch?

    @State private var confirmingDecline = false

    private var benefit: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(es ? ProCatalog.spanishTitle : ProCatalog.title, systemImage: ProCatalog.symbol)
                .font(.subheadline.bold()).foregroundStyle(ProCatalog.ink)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(ProCatalog.accent.opacity(0.30), in: Capsule())
            Text(pitch?.headline ?? (es ? ProCatalog.spanishHeadline : ProCatalog.headline))
                .font(.system(.largeTitle, design: .rounded).bold()).tracking(-0.6)
                .fixedSize(horizontal: false, vertical: true)
            Text(pitch?.lead ?? (es ? ProCatalog.spanishLead : ProCatalog.lead))
                .font(.body).foregroundStyle(ProCatalog.ink.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(es ? ProCatalog.spanishPoints : ProCatalog.points, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                    Text(line).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
            }
            ProExample(es: es)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).foregroundStyle(Color.white)
                .background(ProCatalog.ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(es ? "Sigue gratis" : "Yours for free").font(.subheadline.bold())
                Text(es ? ProCatalog.spanishFree : ProCatalog.free)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).background(ProCatalog.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder private var order: some View {
        VStack(spacing: 5) {
            if let status = store.status(es) {
                HStack {
                    if store.busy { ProgressView().controlSize(.small) }
                    Text(status).font(.footnote).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.updatesFrequently)
                }
            }
            if store.rights.awaitingApproval {
                Button(es ? "¿Se rechazó la solicitud?" : "Was the request declined?") {
                    confirmingDecline = true
                }
                .font(.subheadline.weight(.medium)).frame(minHeight: 44).disabled(store.busy)
                .confirmationDialog(es ? "¿Se rechazó la solicitud anterior?" : "Was your earlier request declined?",
                                    isPresented: $confirmingDecline, titleVisibility: .visible) {
                    Button(es ? "Sí, revisar acceso" : "Yes, recheck access") {
                        Task { await store.acknowledgeDecline() }
                    }
                    Button(es ? "Seguir esperando" : "Keep waiting", role: .cancel) {}
                } message: {
                    Text(es ? "Volveremos a comprobar tu acceso sin iniciar otra compra." :
                        "We’ll check for access again. This won’t start another purchase.")
                }
            } else if store.notice == .unverified {
                Label(es ? "Usa Restaurar compras para verificar tu acceso." : "Use Restore purchases to check access.",
                      systemImage: "arrow.clockwise").font(.footnote.weight(.medium))
            } else if let offer = store.product {
                Text(es ? "Compra única · Sin suscripción" : "One-time purchase · No subscription")
                    .font(.footnote.weight(.medium)).padding(.bottom, 3)
                Button {
                    Task { await store.buy() }
                } label: {
                    Text((es ? "Desbloquear por " : "Unlock for ") + offer.displayPrice)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(ProCatalog.ink, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain).disabled(!store.canBuy).opacity(store.canBuy ? 1 : 0.6)
                .accessibilityIdentifier("pro.buy")
            } else if !store.busy {
                Button {
                    Task { await store.loadPrice() }
                } label: {
                    Label(es ? "Consultar precio" : "Check App Store price", systemImage: "arrow.clockwise")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { links }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 0) { links }
            }
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private var links: some View {
        Button(es ? "Seguir gratis" : "Continue free") { dismiss() }
            .font(.subheadline.bold()).frame(minHeight: 44)
            .accessibilityIdentifier("pro.continueFree")
        Button(es ? "Restaurar compras" : "Restore purchases") {
            Task { await store.restore() }
        }.font(.subheadline).frame(minHeight: 44).disabled(store.busy)
            .accessibilityIdentifier("pro.restore")
    }

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                let inline = typeSize.isAccessibilitySize || bounds.size.height < 510 || typeSize >= .xxLarge
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        benefit
                        details
                        if inline { order }
                    }
                    .frame(maxWidth: 560, alignment: .leading).padding(20)
                    .frame(maxWidth: .infinity)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !inline {
                        order.frame(maxWidth: 560).padding(.horizontal, 20).padding(.top, 12)
                            .frame(maxWidth: .infinity)
                            .background(.regularMaterial)
                            .overlay(alignment: .top) { Divider() }
                    }
                }
            }
            .foregroundStyle(ProCatalog.ink)
            .navigationTitle(ProCatalog.app + " Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(es ? "Cerrar" : "Close") { dismiss() }
                        .accessibilityIdentifier("pro.close")
                }
            }
        }
        .tint(ProCatalog.ink).preferredColorScheme(.light)
        .onAppear { store.pauseReviews() }
        .task { await store.loadPrice() }
        .onDisappear { store.pauseReviews() }
    }
}

struct ProInfoButton: View {
    var spanish = false
    var compact = false
    @State private var info = false
    var body: some View {
        Button { info = true } label: {
            if compact {
                Image(systemName: "info.circle").frame(width: 44, height: 44)
            } else {
                Label(spanish ? "Privacidad y compras" : "Privacy & purchases", systemImage: "info.circle")
                    .frame(minHeight: 44)
            }
        }
        .accessibilityLabel(spanish ? "Privacidad y compras" : "Privacy and purchases")
        .sheet(isPresented: $info) { ProInfoView(es: spanish) }
    }
}

private struct ProInfoView: View {
    @EnvironmentObject private var store: ProAccess
    @Environment(\.dismiss) private var dismiss
    let es: Bool
    @State private var showOffer = false
    var body: some View {
        NavigationStack {
            List {
                Section(ProCatalog.app + " Pro") {
                    Text(es ? ProCatalog.spanishTitle : ProCatalog.title).font(.headline)
                    if store.rights.unlocked {
                        Label(es ? "Pro activado" : "Pro unlocked", systemImage: "checkmark.seal.fill")
                            .font(.headline).foregroundStyle(ProCatalog.ink)
                        Text(es ? ProCatalog.spanishNextStep :
                                ProCatalog.nextStep)
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    } else if store.rights.checked {
                        if store.rights.awaitingApproval {
                            Button(es ? "Ver solicitud" : "View request") { showOffer = true }
                        } else {
                            Text(es ? "Compra opcional de pago único" : "Optional one-time purchase")
                            Button(es ? "Ver qué incluye Pro" : "See what Pro includes") { showOffer = true }
                        }
                        ProRestore(es: es)
                    } else {
                        ProgressView(es ? "Comprobando acceso…" : "Checking access…")
                    }
                }
                Section(es ? "Privacidad" : "Privacy") {
                    Text(es ? ProCatalog.spanishData : ProCatalog.data)
                    Text(es ? "La app no usa publicidad ni analítica de terceros. Apple gestiona las compras. Los enlaces externos se abren fuera de la app." :
                         "This app has no advertising or third-party analytics. Apple handles purchases. Links and shared files you open in other apps are subject to their own policies.")
                    Text(es ? "Al eliminar la app se borran sus datos locales. Las copias de seguridad y los archivos exportados son independientes." :
                         "Deleting the app removes its local data. Device backups and copies saved or shared outside the app are separate.")
                    if let url = URL(string: ProCatalog.privacyURL) {
                        Link(es ? "Política de privacidad" : "Privacy policy", destination: url)
                    }
                }
            }
            .navigationTitle(es ? "Privacidad y compras" : "Privacy & purchases")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(es ? "Listo" : "Done") { dismiss() }
                }
            }
        }.preferredColorScheme(.light).tint(ProCatalog.ink)
        .sensoryFeedback(.success, trigger: store.rights.unlocked) { old, new in !old && new }
        .sheet(isPresented: $showOffer) {
            ProOffer(es: es)
                .onChange(of: store.rights.unlocked) { _, value in if value { showOffer = false } }
        }
    }
}
