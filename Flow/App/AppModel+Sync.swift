import SwiftUI
import FlowKit
#if canImport(UIKit)
import UIKit
#endif

/// Flow Sync in the app: when to talk to the Worker, and how a pull lands in settings (docs/SYNC.md).
/// The merge, the crypto and the client live in FlowKit; this only decides when, and applies the result
/// through the same paths the settings screens use, so services pick the values up as if they were typed.
extension AppModel {
    var syncIsOn: Bool { syncPairing != nil }

    // MARK: When

    /// About three seconds after the last change to a synced value, so typing a key is one write and not one a letter.
    func scheduleSyncPush() {
        guard syncPairing != nil, !applyingSync else { return }
        syncPushTask?.cancel()
        syncPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.runSync()
        }
    }

    /// Straight away: the app coming to the front, a refreshed sign-in, Sync Now. A Marquee Account is looked at too.
    func syncNow() {
        accountSyncNow()
        guard syncPairing != nil else { return }
        syncPushTask?.cancel()
        Task { await runSync() }
    }

    /// One round at a time. A request that arrives mid-round makes the round go again, and waits for that.
    func runSync() async {
        guard syncPairing != nil else { return }
        if let running = syncInFlight {
            syncAgain = true
            await running.value
            return
        }
        let task = Task { await self.syncLoop(createIfMissing: true) }
        syncInFlight = task
        await task.value
    }

    private func syncLoop(createIfMissing: Bool) async {
        isSyncingNow = true
        var create = createIfMissing
        repeat {
            syncAgain = false
            await syncOnce(createIfMissing: create)
            create = true
        } while syncAgain && syncPairing != nil
        isSyncingNow = false
        syncInFlight = nil
    }

    private func syncOnce(createIfMissing: Bool) async {
        guard let pairing = syncPairing else { return }
        do {
            let client = try FlowSyncClient(pairing: pairing, http: http)
            let engine = FlowSyncEngine(client: client, device: Platform.deviceKind)
            let snapshot = await Self.syncedSections(credentials: credentials, settings: settings)
            let outcome = try await engine.sync(local: snapshot, state: syncState, createIfMissing: createIfMissing)
            // Turned off, or switched to another sync, while the request was out.
            guard syncPairing == pairing else { return }
            applySynced(outcome.apply, since: snapshot)
            syncState = outcome.state
            let store = self.store, state = outcome.state
            if !store.contains("settings") { flushSettings() }
            Self.persistence.async { store.save(state, "sync-state") }
            syncLastSynced = outcome.state.lastSyncedAt
            syncError = nil
        } catch is CancellationError {
        } catch FlowError.cancelled {
        } catch FlowSyncError.erased {
            // Erased from another device: sync turns itself off here (the settings stay), and says why.
            guard syncPairing == pairing else { return }
            forgetSyncLocally()
            syncError = FlowSyncError.erased.errorDescription
        } catch {
            if syncPairing == pairing { syncError = Self.syncMessage(error) }
        }
    }

    static func syncMessage(_ error: Error) -> String {
        if let error = error as? FlowSyncError { return error.errorDescription ?? FlowSyncError.unreachable.errorDescription! }
        if let error = error as? FlowError, let text = error.errorDescription { return text }
        return FlowSyncError.unreachable.errorDescription!
    }

    // MARK: Landing a pull

    /// Puts the sections the server won into this device's settings. A section the person changed while the
    /// request was out is left alone: their edit is newer, and goes up on the next round.
    private func applySynced(_ apply: [String: JSONValue], since snapshot: [String: JSONValue]) {
        guard !apply.isEmpty else { return }
        let current = FlowSyncMapping.sections(credentials: credentials, settings: settings)
        var newCredentials = credentials
        var newSettings = settings
        var applied: [String] = []
        for (name, data) in apply where current[name] == snapshot[name] {
            FlowSyncMapping.apply(data, to: name, credentials: &newCredentials, settings: &newSettings)
            applied.append(name)
        }
        FlowSyncMapping.adoptTracker(&newSettings.account, before: credentials, after: newCredentials)
        applyingSync = true
        if newCredentials != credentials { credentials = newCredentials }
        if newSettings != settings { settings = newSettings }
        applyingSync = false
        let touchedServices = applied.contains { [FlowSyncSectionName.keys, FlowSyncSectionName.accounts, FlowSyncSectionName.servers].contains($0) }
        if touchedServices {
            contentVersion += 1
            Task { await refreshLibrary(force: true) }
        }
    }

    /// Before Trakt spends a refresh token: pull, and hand back a newer sign-in if another device already refreshed.
    func traktTokenAfterPull(_ current: OAuthToken) async -> OAuthToken? {
        guard syncPairing != nil || account != nil else { return nil }
        if syncPairing != nil { await runSync() } else { await runAccountSync() }
        guard let latest = credentials.traktToken, latest != current else { return nil }
        return latest
    }

    // MARK: Turning on and off

    /// Makes a new sync key on this device. Returns what went wrong, in words, or nil once the first round worked.
    func turnOnSync(server: String, token: String) async -> String? {
        do {
            return await startSync(try FlowSyncPairing(key: FlowSyncKey.generate(), server: server, token: token), joining: false)
        } catch {
            return Self.syncMessage(error)
        }
    }

    /// Joins the sync another device made. A key with nothing on the server is refused rather than started afresh.
    func joinSync(_ pairing: FlowSyncPairing) async -> String? {
        await startSync(pairing, joining: true)
    }

    private func startSync(_ pairing: FlowSyncPairing, joining: Bool) async -> String? {
        while let running = syncInFlight { await running.value }
        let previous = (syncPairing, syncState, syncLastSynced)
        syncPushTask?.cancel()
        syncPairing = pairing
        syncState = FlowSyncState()
        syncError = nil
        let task = Task { await self.syncLoop(createIfMissing: !joining) }
        syncInFlight = task
        await task.value
        if let failure = syncError {
            // It didn't work: stay as before, and say why.
            (syncPairing, syncState, syncLastSynced) = previous
            syncError = nil
            return failure
        }
        syncPairingStore.save(pairing)
        return nil
    }

    /// Forgets the key on this device and keeps the local settings. With `erase`, deletes the server's copy first,
    /// so no other device can sync until someone turns Sync on again.
    func turnOffSync(erase: Bool) async -> String? {
        guard let pairing = syncPairing else { return nil }
        if erase {
            do {
                try await FlowSyncClient(pairing: pairing, http: http).delete()
            } catch {
                return Self.syncMessage(error)
            }
        }
        while let running = syncInFlight { await running.value }
        forgetSyncLocally()
        return nil
    }

    private func forgetSyncLocally() {
        syncPushTask?.cancel()
        syncPairing = nil
        syncPairingStore.save(nil)
        syncState = FlowSyncState()
        let store = self.store
        Self.persistence.async { store.remove("sync-state") }
        syncLastSynced = nil
        syncError = nil
    }
}

/// A flow://account link waiting on its confirmation sheet. The plan is made when the link arrives, so what the sheet says
/// doesn't change underneath it once the login starts.
enum PendingAccountLink {
    case open(AccountLink, AccountLinkPlan)
    /// The link couldn't be read; the sentence says what to do next.
    case unreadable(String)
}

// MARK: - Marquee Accounts

/// Marquee Accounts in the app: when to talk to the account server, and how a pull lands in settings and the library
/// (docs/SYNC.md). The number, the keys, the merge and the client live in FlowKit; this only decides when, and puts the
/// result in through the same paths the screens use, so everything picks it up as if it had been done here.
extension AppModel {
    var accountIsOn: Bool { account != nil }

    /// The server this build names (`FLOW_ACCOUNT_SERVER_HOST`), else the one typed under Settings.
    var accountServerURL: URL? { AccountServer.resolve(build: BundleKeys.accountServerHost, typed: accountServerText) }
    var accountServerIsBuiltIn: Bool { AccountServer.url(BundleKeys.accountServerHost) != nil }

    /// The watchlist's arrangement and when it was made, from the keys Library keeps it under.
    var accountOrder: AccountOrder? {
        get {
            let defaults = UserDefaults.standard
            let keys = (defaults.stringArray(forKey: "flow.watchlistOrder") ?? []).compactMap(MediaKey.init(string:))
            if let stamp = defaults.object(forKey: "flow.watchlistOrderUpdatedAt") as? Double {
                return AccountOrder(keys: keys, updatedAt: Date(timeIntervalSince1970: stamp))
            }
            // Arranged before the time was kept: it counts from now, once.
            guard !keys.isEmpty else { return nil }
            let now = Date().timeIntervalSince1970
            defaults.set(now, forKey: "flow.watchlistOrderUpdatedAt")
            return AccountOrder(keys: keys, updatedAt: Date(timeIntervalSince1970: now))
        }
        set {
            let defaults = UserDefaults.standard
            guard let newValue else {
                defaults.removeObject(forKey: "flow.watchlistOrder")
                defaults.removeObject(forKey: "flow.watchlistOrderUpdatedAt")
                return
            }
            defaults.set(newValue.keys.map(\.description), forKey: "flow.watchlistOrder")
            defaults.set(newValue.updatedAt.timeIntervalSince1970, forKey: "flow.watchlistOrderUpdatedAt")
        }
    }

    // MARK: When

    /// About three seconds after the last change, so ticking several episodes is one write. A change that is only a
    /// resume point waits up to a minute, since those tick every few seconds while something plays.
    func scheduleAccountPush(progressOnly: Bool = false) {
        guard account != nil, !applyingAccount else { return }
        if progressOnly {
            guard accountProgressTask == nil, accountPushTask == nil else { return }
            accountProgressTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.accountProgressTask = nil
                await self.runAccountSync()
            }
            return
        }
        accountPushTask?.cancel()
        accountPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.accountPushTask = nil
            await self.runAccountSync()
        }
    }

    /// A library change as `localLibraryDidChange` sees it. What the last pull put in place isn't the person's own change.
    func noteAccountLibraryChange(from old: LocalLibrary, to new: LocalLibrary) {
        guard account != nil else { return }
        if let applied = accountAppliedLibrary {
            accountAppliedLibrary = nil
            if applied == new { return }
        }
        scheduleAccountPush(progressOnly: new.onlyResumePointsDiffer(from: old))
    }

    /// Straight away: launch, the app coming to the front, Sync Now.
    func accountSyncNow() {
        #if DEBUG
        if account == nil { logInForTesting() }
        #endif
        guard account != nil else { return }
        accountPushTask?.cancel()
        accountPushTask = nil
        accountProgressTask?.cancel()
        accountProgressTask = nil
        Task { await runAccountSync() }
    }

    /// The app going to the background writes what is waiting at once, so a resume point isn't lost with it. `leaving` is the
    /// player recording where its film was left, which has to be in the library before the library goes up.
    func flushAccount(after leaving: Task<Void, Never>? = nil) {
        guard account != nil, leaving != nil || accountPushTask != nil || accountProgressTask != nil else { return }
        #if os(iOS) || os(tvOS)
        // The system gives a few seconds to finish what was started as the app left.
        let box = AccountBackgroundTask()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "Marquee Account") {
            UIApplication.shared.endBackgroundTask(box.id)
            box.id = .invalid
        }
        #endif
        Task {
            await leaving?.value
            accountPushTask?.cancel()
            accountPushTask = nil
            accountProgressTask?.cancel()
            accountProgressTask = nil
            await runAccountSync()
            #if os(iOS) || os(tvOS)
            if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id) }
            #endif
        }
    }

    /// One round at a time. A request that arrives mid-round makes the round go again, and waits for that.
    func runAccountSync() async {
        guard account != nil else { return }
        if let running = accountInFlight {
            accountAgain = true
            await running.value
            return
        }
        let task = Task { await self.accountLoop() }
        accountInFlight = task
        await task.value
    }

    private func accountLoop() async {
        isSyncingAccount = true
        accountProgressTask?.cancel()
        accountProgressTask = nil
        repeat {
            accountAgain = false
            await accountSyncOnce()
        } while accountAgain && account != nil
        isSyncingAccount = false
        accountInFlight = nil
    }

    private func accountSyncOnce() async {
        guard let credentials = account else { return }
        do {
            let client = try await accountClient(for: credentials)
            let snapshot = await accountSnapshot()
            let outcome = try await AccountSyncEngine(client: client, device: Platform.deviceKind).sync(local: snapshot, state: accountState)
            // Logged out, or into another account, while the request was out.
            guard account == credentials else { return }
            await landAccount(outcome, snapshot: snapshot)
            accountState = outcome.state
            saveAccountState()
            accountLastSynced = outcome.state.lastSyncedAt
            accountError = nil
        } catch is CancellationError {
        } catch {
            if account == credentials { accountError = Self.accountMessage(error) }
        }
    }

    static func accountMessage(_ error: Error) -> String {
        if let error = error as? AccountError { return error.errorDescription ?? AccountError.unreachable.errorDescription! }
        if let error = error as? FlowError, let text = error.errorDescription { return text }
        return AccountError.unreachable.errorDescription!
    }

    func accountClient(for credentials: AccountCredentials) async throws -> AccountClient {
        guard let server = URL(string: credentials.server) else { throw AccountError.invalidServer }
        let keys: AccountKeys
        if let cached = accountKeysCache, cached.number == credentials.number {
            keys = cached.keys
        } else {
            // The slow step, off the main thread.
            keys = await AccountKeys.derive(number: credentials.number)
            accountKeysCache = (credentials.number, keys)
        }
        return AccountClient(server: server, keys: keys, http: http)
    }

    private func accountSnapshot() async -> AccountLocal {
        // All from one moment: something changed while the sections are being written goes up on the next round.
        let sources = settings.sources.lastSources, order = accountOrder
        async let sections = Self.syncedSections(credentials: credentials, settings: settings)
        return AccountLocal(settings: await sections, library: await local.library, sources: sources, order: order)
    }

    /// Off the main thread. Writing every setting out takes a couple of hundred milliseconds, and a round starts just as a film
    /// does (its source is remembered), so the app stood still between the press and the picture.
    private static func syncedSections(credentials: Credentials, settings: AppSettings) async -> [String: JSONValue] {
        await Task.detached(priority: .utility) { FlowSyncMapping.sections(credentials: credentials, settings: settings) }.value
    }

    private func saveAccountState() {
        let store = self.store, state = accountState, library = localLibrary
        // The state is only read back beside the files it describes, so they exist first.
        if !store.contains("settings") { flushSettings() }
        Self.persistence.async {
            if !store.contains("library") { store.save(library, "library") }
            store.save(state, "account-state")
        }
    }

    // MARK: Landing a pull

    /// Puts what the account's copy won into settings, the remembered sources, the watchlist's order and the library. A
    /// thing the person changed while the request was out is left alone: it is newer, and goes up on the next round.
    private func landAccount(_ outcome: AccountOutcome, snapshot: AccountLocal) async {
        applyingAccount = true
        applySynced(outcome.settingsApply, since: snapshot.settings)
        if settings.sources.lastSources == snapshot.sources, outcome.sources != snapshot.sources {
            settings.sources.lastSources = outcome.sources
        }
        applyingAccount = false

        if let order = outcome.order, order != snapshot.order, accountOrder == snapshot.order {
            accountOrder = order
            contentVersion += 1
        }

        if outcome.library != snapshot.library {
            accountAppliedLibrary = outcome.library
            if await local.replace(with: outcome.library, unlessChangedSince: snapshot.library) {
                await refreshLibrary(force: true)
            } else {
                accountAppliedLibrary = nil
            }
        }
    }

    // MARK: Create, log in, out, delete

    /// Makes a number, registers it and uploads what this device holds. The number is left in `pendingAccountNumber` for
    /// the "write this down" step. Returns what went wrong, in words, or nil.
    func createAccount() async -> String? {
        if account != nil { return "This device is already logged in to an account." }
        guard let server = accountServerURL else { return AccountError.noServer.errorDescription }
        while let running = accountInFlight { await running.value }
        do {
            let made = try await AccountLifecycle.create(server: server, http: http)
            accountKeysCache = (made.number, made.client.keys)
            let credentials = AccountCredentials(number: made.number, server: server.absoluteString)
            if let failure = await beginAccount(credentials) {
                // The first upload failed: the account is deleted again, so a number the person never saw doesn't linger.
                try? await made.client.delete()
                accountKeysCache = nil
                return failure
            }
            pendingAccountNumber = made.number
            return nil
        } catch {
            return Self.accountMessage(error)
        }
    }

    /// Logs in with a typed number. What this device holds is kept and merged with the account's, never dropped. A link names
    /// its server; a typed number uses the build's or the typed Account Server.
    func logInToAccount(_ input: String, server named: URL? = nil) async -> String? {
        if account != nil { return "This device is already logged in to an account." }
        guard let server = named ?? accountServerURL else {
            let enteredAddress = !accountServerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return (enteredAddress ? AccountError.invalidServer : AccountError.noServer).errorDescription
        }
        while let running = accountInFlight { await running.value }
        do {
            let found = try await AccountLifecycle.login(number: input, server: server, http: http)
            accountKeysCache = (found.number, found.client.keys)
            return await beginAccount(AccountCredentials(number: found.number, server: server.absoluteString))
        } catch {
            return Self.accountMessage(error)
        }
    }

    #if DEBUG
    /// The test copy logs in by itself with the number scripts/test-account.sh keeps in the Mac's keychain, so a reset or
    /// another simulator needs nothing typed. Only a copy that can't write takes it, and the number is never logged.
    private static var triedTestLogin = false
    private func logInForTesting() {
        guard !Self.triedTestLogin else { return }
        let given = ProcessInfo.processInfo.environment
        guard WriteGuard.isOn, accountInFlight == nil, let number = given["FLOW_TEST_ACCOUNT"], !number.isEmpty,
              let server = AccountServer.url(given["FLOW_TEST_ACCOUNT_SERVER"]) else { return }
        // The app coming to the front asks again while the first try is still out.
        Self.triedTestLogin = true
        Task {
            let failure = await logInToAccount(number, server: server)
            Self.triedTestLogin = failure == nil
            print("Test account: \(failure ?? "logged in")")
        }
    }
    #endif

    /// The build's own account server, as an origin; nil for a build that names none.
    var builtInAccountServer: String? { AccountServer.url(BundleKeys.accountServerHost)?.absoluteString }

    /// What opening this account link should do here (see `AccountLinkPlan`).
    func accountLinkPlan(for link: AccountLink) -> AccountLinkPlan {
        AccountLinkPlan(link: link, current: account, builtInServer: builtInAccountServer)
    }

    /// Logs in with an account link from the website, on the server the person chose. A device that is logged in to another
    /// account is switched the way Log Out and Log In would do it by hand: the account is checked first, so a wrong link can't
    /// leave the device logged out, then `logOutOfAccount` (keeping or clearing this device's data as asked) and the usual
    /// login. A build without a server of its own remembers the link's, as if it had been typed. Returns what went wrong, in
    /// words, or nil.
    func logIn(with link: AccountLink, plan: AccountLinkPlan, server: String, clearingData: Bool) async -> String? {
        guard let url = URL(string: server) else { return AccountLinkError.invalidServer.errorDescription }
        if account != nil {
            while let running = accountInFlight { await running.value }
            do { _ = try await AccountLifecycle.login(number: link.number, server: url, http: http) } catch { return Self.accountMessage(error) }
            await logOutOfAccount(clearingData: clearingData)
        }
        let failure = await logInToAccount(link.number, server: url)
        if failure == nil, let save = plan.serverToSave, save == server { accountServerText = save }
        return failure
    }

    /// Runs the first sync. If it fails, this device stays as it was, and the problem comes back in words.
    private func beginAccount(_ credentials: AccountCredentials) async -> String? {
        accountPushTask?.cancel()
        accountPushTask = nil
        accountProgressTask?.cancel()
        accountProgressTask = nil
        account = credentials
        accountState = AccountSyncState()
        accountError = nil
        let task = Task { await self.accountLoop() }
        accountInFlight = task
        await task.value
        if let failure = accountError {
            account = nil
            accountState = AccountSyncState()
            accountLastSynced = nil
            accountError = nil
            return failure
        }
        accountStore.save(credentials)
        return nil
    }

    /// Forgets the number, the keys and what was synced on this device, and stops syncing. Clearing never deletes anything
    /// from the account, and the account is forgotten first so the clearing isn't mistaken for removing everything from it.
    func logOutOfAccount(clearingData: Bool) async {
        accountPushTask?.cancel()
        accountPushTask = nil
        accountProgressTask?.cancel()
        accountProgressTask = nil
        forgetAccountLocally()
        guard clearingData else { return }
        forgetPlayedFiles()
        forgetUpNext()
        // A fresh install, but not one that writes the empty library over iCloud's copy.
        var fresh = AppSettings()
        fresh.sync.iCloudEnabled = false
        credentials = Credentials()
        settings = fresh
        // Settings put back to how a new install has them aren't a choice that should win over iCloud's copy.
        settings.sync.cloudChangeWaitingSince = nil
        accountOrder = nil
        accountAppliedLibrary = nil
        await local.replace(LocalLibrary())
        await refreshLibrary(force: true)
        contentVersion += 1
    }

    private func forgetAccountLocally() {
        account = nil
        accountStore.save(nil)
        accountState = AccountSyncState()
        accountKeysCache = nil
        accountLastSynced = nil
        accountError = nil
        pendingAccountNumber = nil
        let store = self.store
        Self.persistence.async { store.remove("account-state") }
    }

    /// Deletes the account and every value in it, then logs out here with this device's data kept. Other devices find out
    /// at their next sync. Returns what went wrong, in words, or nil.
    func deleteAccount() async -> String? {
        guard let credentials = account else { return nil }
        do {
            let client = try await accountClient(for: credentials)
            try await client.delete()
        } catch {
            return "Couldn’t delete it. " + Self.accountMessage(error)
        }
        await logOutOfAccount(clearingData: false)
        return nil
    }

    /// One tap from Marquee Sync: make an account from what this device holds (it is all synced already), then forget the
    /// pairing. The old record stays on the Worker until it is erased from a device that still has the pairing.
    func moveToAccount() async -> String? {
        if let failure = await createAccount() { return failure }
        while let running = syncInFlight { await running.value }
        forgetSyncLocally()
        return nil
    }
}

#if os(iOS) || os(tvOS)
/// The system's handle on the few seconds it grants a leaving app.
final class AccountBackgroundTask: @unchecked Sendable {
    var id: UIBackgroundTaskIdentifier = .invalid
}
#endif
