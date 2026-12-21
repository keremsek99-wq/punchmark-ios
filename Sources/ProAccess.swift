import Foundation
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
        checked = true
    }

    @discardableResult
    mutating func consume(_ receipt: Receipt?) -> Bool {
        guard let receipt, accepts(receipt) else { return false }
        generation += 1
        checked = true
        unlocked = !receipt.revoked
        return true
    }

    var allowsPurchase: Bool { checked && !unlocked }
}

@MainActor
final class ProAccess: ObservableObject {
    enum Action { case idle, loading, buying, restoring }
    enum Notice { case noPrice, unverified, pending, unavailable, noPurchase, cancelled, restored, revoked }
    @Published private(set) var rights = ProRights(expectedID: ProCatalog.id)
    @Published private(set) var action = Action.idle
    @Published private(set) var notice: Notice?
    @Published private(set) var product: Product?
    private var listener: Task<Void, Never>?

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
        guard !busy, !rights.unlocked else { return }
        action = .loading
        defer { action = .idle }
        if notice == .noPrice || notice == .unavailable { notice = nil }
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
        action = .buying
        notice = nil
        defer { action = .idle }
        do {
            switch try await product.purchase() {
            case .success(let result): await deliver(result)
            case .pending: if !rights.unlocked { notice = .pending }
            case .userCancelled: notice = .cancelled
            @unknown default: notice = .unavailable
            }
        } catch { notice = .unavailable }
    }

    // Called only by the explicit restore button. AppStore.sync can show a sign-in prompt.
    func restore() async {
        guard !busy else { return }
        action = .restoring
        notice = nil
        defer { action = .idle }
        do {
            try await AppStore.sync()
            await refresh()
            if rights.unlocked { notice = .restored }
            else if notice == nil { notice = .noPurchase }
        } catch { notice = .unavailable }
    }

    func clearPendingHint() {
        if notice == .pending { notice = nil }
    }

    func status(_ es: Bool) -> String? {
        switch action {
        case .loading: return es ? "Buscando el precio…" : "Getting the App Store price…"
        case .buying: return es ? "Esperando a Apple…" : "Waiting for Apple…"
        case .restoring: return es ? "Restaurando compras…" : "Restoring purchases…"
        case .idle: break
        }
        switch notice {
        case .noPrice: return es ? "Precio no disponible. Inténtalo otra vez." : "Price unavailable. Try again later."
        case .unverified: return es ? "No se pudo verificar la compra. Prueba a restaurarla." : "We couldn’t verify this purchase. Try restoring it."
        case .pending: return es ? "Pendiente de aprobación. Puedes seguir estudiando." : "Awaiting approval. You can keep using the free tools."
        case .unavailable: return es ? "No se pudo conectar con Apple. Vuelve a intentarlo." : "Couldn’t complete the request with Apple. Try again."
        case .noPurchase: return es ? "No hay compras para restaurar con esta cuenta." : "No purchase found for this Apple Account."
        case .cancelled: return es ? "Compra cancelada." : "Purchase cancelled."
        case .restored: return es ? "Compra restaurada." : "Purchase restored."
        case .revoked: return es ? "El acceso Pro ya no está activo." : "Pro access is no longer active."
        case nil: return nil
        }
    }
}

@MainActor
struct ProHost<Content: View>: View {
    @StateObject private var store = ProAccess()
    @Environment(\.scenePhase) private var phase
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.environmentObject(store)
            .task { await store.refresh() }
            .onChange(of: phase) { _, next in
                if next == .active && store.action != .restoring { Task { await store.refresh() } }
            }
    }
}

struct ProGate<Content: View>: View {
    @EnvironmentObject private var store: ProAccess
    private let spanish: Bool
    private let feature: () -> Content
    init(spanish: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.spanish = spanish
        feature = content
    }
    var body: some View {
        if store.rights.unlocked { feature() }
        else if !store.rights.checked {
            ProgressView(spanish ? "Comprobando acceso…" : "Checking access…")
                .task { await store.refresh() }
        } else { ProOffer(es: spanish) }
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
    @EnvironmentObject private var store: ProAccess
    let es: Bool
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    HStack {
                        Image(systemName: ProCatalog.symbol).font(.largeTitle)
                            .foregroundStyle(ProCatalog.ink)
                            .frame(width: 64, height: 64)
                            .background(ProCatalog.accent, in: RoundedRectangle(cornerRadius: 18))
                        Spacer()
                        Text(ProCatalog.app + " Pro").font(.headline)
                    }
                    Text(es ? "Plan de examen" : ProCatalog.title)
                        .font(.largeTitle.bold())
                    Text(es ? "Organiza el repaso hasta el día del examen." : ProCatalog.lead)
                        .font(.title3).fixedSize(horizontal: false, vertical: true)
                    ForEach(es ? ProCatalog.spanishPoints : ProCatalog.points, id: \.self) { line in
                        Label(line, systemImage: "checkmark.circle.fill").font(.body)
                    }
                    Divider()
                    Text(es ? "Incluido gratis" : "Included for free")
                        .font(.subheadline.bold())
                    Text(es ? "Las 140 preguntas, los simulacros y el repaso de errores." : ProCatalog.free)
                        .font(.subheadline).foregroundStyle(.secondary)
                    VStack(spacing: 8) {
                        if let offer = store.product {
                            Button {
                                Task { await store.buy() }
                            } label: {
                                Text((es ? "Desbloquear por " : "Unlock for ") + offer.displayPrice)
                                    .font(.headline).multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, minHeight: 52)
                                    .padding(.horizontal, 6)
                                    .foregroundStyle(.white)
                                    .background(ProCatalog.ink, in: RoundedRectangle(cornerRadius: 15))
                            }.buttonStyle(.plain).disabled(!store.canBuy).opacity(store.canBuy ? 1 : 0.55)
                        } else if !store.busy {
                            Button(es ? "Volver a consultar el precio" : "Retry price") {
                                Task { await store.loadPrice() }
                            }.buttonStyle(.borderedProminent)
                        }
                        Text(es ? "Pago único. Sin renovación." : "One-time purchase. No renewal.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ProRestore(es: es)
                        Button(es ? "Seguir gratis" : "Continue free") { dismiss() }
                            .font(.headline).frame(minHeight: 44)
                    }.frame(maxWidth: .infinity)
                }.padding(22).frame(maxWidth: 570)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(es ? "Cerrar" : "Close") { dismiss() }
                }
            }
        }
        .tint(ProCatalog.ink).preferredColorScheme(.light)
        .task { await store.loadPrice() }
        .onDisappear { store.clearPendingHint() }
        .task(id: store.notice) {
            if store.notice == .pending {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { store.clearPendingHint() }
            }
        }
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
    var body: some View {
        NavigationStack {
            List {
                Section(ProCatalog.app + " Pro") {
                    Text(es ? "Plan de examen" : ProCatalog.title).font(.headline)
                    if store.rights.checked {
                        Text(store.rights.unlocked ? (es ? "Desbloqueado" : "Unlocked") :
                             (es ? "Compra opcional de pago único" : "Optional one-time purchase"))
                    }
                    ProRestore(es: es)
                }
                Section(es ? "Privacidad" : "Privacy") {
                    Text(es ? "El progreso, los errores, los marcadores y tu fecha de examen se guardan en este dispositivo. Puedes borrar el progreso desde Inicio." : ProCatalog.data)
                    Text(es ? "La app no usa publicidad ni analítica de terceros. Apple gestiona las compras. Los enlaces externos se abren fuera de la app." :
                         "This app has no advertising or third-party analytics. Apple handles purchases. Links and shared files you open in other apps are subject to their own policies.")
                    Text(es ? "Al eliminar la app se borran sus datos locales. Las copias de seguridad y los archivos exportados son independientes." :
                         "Deleting the app removes its local data. Device backups and copies saved or shared outside the app are separate.")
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
    }
}
