#if canImport(StoreKitTest)
import Foundation
import XCTest
import StoreKit
import StoreKitTest
import Testing
@testable import PaperTackUI

/// Apple’s local StoreKit environment, never a production entitlement override.
/// App-hosted: the `PaperTack-MacSubscriptions` scheme runs these in the Mac
/// app (no simulator), `PaperTack-Subscriptions` in the iOS app.
private final class SubscriptionTestBundle: NSObject {}

@Suite(.serialized) @MainActor struct SubscriptionStoreKitTests {
    private static let legal = (privacy: URL(string: "https://legal.invalid/privacy"), terms: URL(string: "https://legal.invalid/terms"))

    @Test func trialCancellationExpiryAndRefundUseVerifiedStoreKitState() async throws {
        let session = try await freshSession()
        defer { session.clearTransactions() }
        let ids = ["test.papertack.pro.monthly", "test.papertack.pro.yearly"]
        let store = SubscriptionStore(configuration: .init(productIDs: ids, privacyURL: Self.legal.privacy, termsURL: Self.legal.terms))
        await store.start()
        #expect(store.products.count == 2)
        #expect(store.state.kind == .free)
        #expect(store.eligibleTrialIDs == Set(ids))
        expectLocked(store, "before buying")
        let monthly = try #require(store.products.first { $0.id == ids[0] })
        await store.purchase(monthly)
        await awaitPurchase(store, "monthly")
        #expect(store.hasProAccess)
        #expect(store.state.kind == .trial)
        #expect(store.state.remainingDays() == 7)
        expectUnlocked(store, "in the free week")
        await store.refresh()
        #expect(store.eligibleTrialIDs.isEmpty)
        let transaction = try #require(session.allTransactions().filter { $0.productIdentifier == ids[0] }.max { $0.purchaseDate < $1.purchaseDate })
        try session.disableAutoRenewForTransaction(identifier: transaction.identifier)
        #expect(session.allTransactions().first { $0.identifier == transaction.identifier }?.autoRenewingEnabled == false)
        await settle(store) { $0.state.kind == .canceled }
        if store.state.kind != .canceled {
            for status in try await monthly.subscription!.status {
                if case .verified(let renewal) = status.renewalInfo {
                    print("TEST queried renewal: autoRenew=\(renewal.willAutoRenew), signed=\(renewal.signedDate), state=\(status.state.rawValue)")
                }
            }
            print("TEST refresh success=\(store.lastRefreshSucceeded), message=\(store.message ?? "none")")
        }
        #expect(store.state.kind == .canceled)
        #expect(store.hasProAccess)
        expectUnlocked(store, "canceled, until the period ends")
        try session.expireSubscription(productIdentifier: ids[0])
        await settle(store) { !$0.hasProAccess && $0.state.kind == .expired }
        if store.hasProAccess {
            for status in try await monthly.subscription!.status {
                if case .verified(let t) = status.transaction {
                    print("TEST expiry status=\(status.state.rawValue), expiration=\(String(describing: t.expirationDate)), id=\(t.id)")
                }
            }
        }
        #expect(!store.hasProAccess)
        #expect(store.state.kind == .expired)
        expectLocked(store, "expired")
        // Bought again in the app, as a person would. (`SKTestSession.buyProduct`,
        // a purchase made off the device, fails in the Mac app: TransactionError 3.)
        let yearly = try #require(store.products.first { $0.id == ids[1] })
        await store.purchase(yearly)
        await awaitPurchase(store, "yearly after expiry")
        await settle(store) { $0.hasProAccess && $0.state.productID == ids[1] }
        #expect(store.hasProAccess)
        expectUnlocked(store, "bought again")
        let latest = try #require(session.allTransactions().last)
        // The local store's refund is Apple's revocation: the transaction
        // gets a revocation date and the entitlement goes away.
        try session.refundTransaction(identifier: latest.identifier)
        await settle(store) { !$0.hasProAccess }
        #expect(!store.hasProAccess)
        expectLocked(store, "refunded")
    }

    /// The owner's prices (2026-12-02): US $0.99 a month, $7.99 a year. The
    /// paywall shows `displayPrice` as StoreKit gives it and works out no
    /// discount from it. An ordinary renewal keeps Pro and ends the free week.
    @Test func ownersPricesAndAnOrdinaryRenewal() async throws {
        let session = try await freshSession()
        defer { session.clearTransactions() }
        let ids = ["test.papertack.pro.monthly", "test.papertack.pro.yearly"]
        let store = SubscriptionStore(configuration: .init(productIDs: ids, privacyURL: Self.legal.privacy, termsURL: Self.legal.terms))
        await store.start()
        let monthly = try #require(store.products.first { $0.id == ids[0] })
        let yearly = try #require(store.products.first { $0.id == ids[1] })
        #expect(store.products.map(\.id) == ids, "monthly first, then yearly")
        #expect(monthly.price == Decimal(string: "0.99"))
        #expect(yearly.price == Decimal(string: "7.99"))
        #expect(monthly.displayPrice == "$0.99")
        #expect(yearly.displayPrice == "$7.99")
        #expect(SubscriptionStore.hasSevenDayTrial(monthly) && SubscriptionStore.hasSevenDayTrial(yearly))

        await store.purchase(yearly)
        await awaitPurchase(store, "yearly")
        #expect(store.state.kind == .trial)
        let trialEnd = try #require(store.state.accessUntil)
        try session.forceRenewalOfSubscription(productIdentifier: ids[1])
        await settle(store) { $0.state.kind == .active && ($0.state.accessUntil ?? .distantPast) > trialEnd }
        #expect(store.state.kind == .active)
        #expect(store.state.productID == ids[1])
        #expect((store.state.accessUntil ?? .distantPast) > trialEnd)
        #expect(store.state.renewalDate != nil, "auto-renew is still on")
        #expect(store.state.trialEnd == nil)
        expectUnlocked(store, "renewed")
    }

    @Test func failedPendingAndRestoredPurchases() async throws {
        let session = try await freshSession()
        defer { session.clearTransactions() }
        let id = "test.papertack.pro.monthly"
        let configuration = SubscriptionConfiguration(productIDs: [id], privacyURL: Self.legal.privacy, termsURL: Self.legal.terms)
        let store = SubscriptionStore(configuration: configuration)
        await store.start()
        let product = try #require(store.products.first)
        // The runtime maps injected userCancelled to unknown ASD error 907.
        // Normal PurchaseResult.userCancelled is covered by SubscriptionStateTests.
        try await session.setSimulatedError(.generic(.unknown), forAPI: .purchase)
        await store.purchase(product)
        #expect(store.message == L10n.proPurchaseError)
        #expect(!store.hasProAccess)
        try await session.setSimulatedError(nil, forAPI: .purchase)
        session.askToBuyEnabled = true
        await store.purchase(product)
        #expect(store.message == L10n.proPending)
        #expect(!store.hasProAccess)
        expectLocked(store, "waiting for Ask to Buy")
        // The failed purchase can leave a transaction of its own: approve the one waiting.
        let waiting = session.allTransactions().filter { $0.pendingAskToBuyConfirmation }
        let transaction = try #require(waiting.last)
        try session.approveAskToBuyTransaction(identifier: transaction.identifier)
        // Pro is granted by Transaction/Status.updates, without another purchase.
        let deadline = Date().addingTimeInterval(45)
        while !store.hasProAccess && Date() < deadline { try await Task.sleep(for: .milliseconds(250)) }
        #expect(store.hasProAccess)
        expectUnlocked(store, "Ask to Buy approved")
        await store.restore()
        #expect(store.hasProAccess)
        #expect(store.message == L10n.proRestored)

        // A store with nothing in memory, as after a relaunch: no Pro until
        // StoreKit says so, then Restore finds it. (The same local store holds
        // the purchase, so this is not restore on another device: sandbox.)
        let relaunched = SubscriptionStore(configuration: configuration)
        #expect(!relaunched.hasProAccess, "nothing persisted grants Pro")
        await relaunched.restore()
        #expect(relaunched.hasProAccess)
        #expect(relaunched.message == L10n.proRestored)
        expectUnlocked(relaunched, "restored")
    }

    @Test(arguments: [false, true])
    func billingRetryOnlyGrantsAccessDuringGrace(_ grace: Bool) async throws {
        let session = try await freshSession()
        session.shouldEnterBillingRetryOnRenewal = true
        session.billingGracePeriodIsEnabled = grace
        session.timeRate = .realTime
        defer { session.resetToDefaultState(); session.clearTransactions() }
        let id = "test.papertack.pro.monthly"
        let store = SubscriptionStore(configuration: .init(productIDs: [id], privacyURL: Self.legal.privacy, termsURL: Self.legal.terms))
        await store.start()
        let product = try #require(store.products.first)
        await store.purchase(product)
        await awaitPurchase(store, "monthly, billing grace \(grace)")
        #expect(store.hasProAccess)
        try session.forceRenewalOfSubscription(productIdentifier: id)
        await settle(store) { $0.state.kind == .billingIssue }
        #expect(store.state.kind == .billingIssue)
        #expect(store.hasProAccess == grace)
        if grace { expectUnlocked(store, "billing grace period") } else { expectLocked(store, "billing retry without grace") }
        // Resolving the billing issue (`resolveIssueForTransaction`) is not
        // tested here: in the Mac app the local store brought Pro back in only
        // 8 of 18 tries (2026-12-04). It is a sandbox check.
    }

    /// A local test session with no transactions. After `clearTransactions()`
    /// the Mac app's StoreKit can keep answering from what it saw before, and
    /// a purchase made next was then missing from `Transaction.currentEntitlements`
    /// (2026-12-04). Syncing with the local store starts from what it holds.
    private func freshSession() async throws -> SKTestSession {
        let fixture = try #require(Bundle(for: SubscriptionTestBundle.self).url(forResource: "PaperTack", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: fixture)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        try? await AppStore.sync()
        return session
    }

    /// Waits for Pro through the store's own listeners (transaction and status
    /// updates), without asking it to refresh. In the Mac app a purchase can
    /// reach `Transaction.currentEntitlements` about half a second after
    /// `purchase()` returns; the listeners must bring it in well before the
    /// store's 60-second refresh.
    private func awaitPurchase(_ store: SubscriptionStore, _ when: String) async {
        let start = Date()
        while !store.hasProAccess && Date().timeIntervalSince(start) < 20 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let elapsed = Date().timeIntervalSince(start)
        print("TEST purchase seen after \(String(format: "%.1f", elapsed)) s (\(when)): pro=\(store.hasProAccess) state=\(store.state.kind)")
        #expect(elapsed < 5, "Pro after \(elapsed) s: \(when)")
    }

    private func settle(_ store: SubscriptionStore, until ready: (SubscriptionStore) -> Bool) async {
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            await store.refresh()
            if ready(store) { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Pro on: every Pro feature is allowed, and no ad (nor the Mac's Pro card) shows.
    private func expectUnlocked(_ store: SubscriptionStore, _ when: Comment) {
        #expect(ProFeature.allCases.allSatisfy(store.allows), when)
        #expect(!Ads.seesAds(store), when)
    }

    /// Pro off: every Pro feature is refused by name, and ads show.
    private func expectLocked(_ store: SubscriptionStore, _ when: Comment) {
        #expect(!ProFeature.allCases.contains(where: store.allows), when)
        for feature in ProFeature.allCases {
            #expect(throws: ProAccessError.self, when) { try store.require(feature) }
        }
        #expect(Ads.seesAds(store), when)
    }
}
#endif
