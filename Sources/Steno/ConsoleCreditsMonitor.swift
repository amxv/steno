import AppKit
import StenoCore

/// Keeps the Claude Console credit balance for the menu bar and the Usage tab.
/// The session key lives in the login Keychain, separate from provider API keys,
/// and is read for each refresh so a change made from the command line applies.
final class ConsoleCreditsMonitor: ObservableObject {
    static let keychainService = "com.amxv.steno.console-session"
    static let keychainAccount = "claude-console"

    @Published private(set) var state = ConsoleCreditsState() { didSet { onChange?() } }
    var onChange: (() -> Void)?
    private let secrets: any SecretStore
    private let cache: ConsoleCreditsCache
    private let client: ConsoleCreditsClient
    private var timer: Timer?
    private var wake: NSObjectProtocol?
    private var task: Task<Void, Never>?
    /// Bumped on connect and disconnect, so a reply for the previous session is dropped.
    private var generation = 0

    /// `selectedID` is the saved organization choice; nil shows the one holding the most credit.
    init(folder: URL, selectedID: String? = nil,
         secrets: any SecretStore = KeychainSecretStore(service: keychainService, caches: false),
         client: ConsoleCreditsClient = .live()) {
        self.secrets = secrets
        self.client = client
        cache = ConsoleCreditsCache(file: folder.appending(path: "console-credits.json"))
        state = ConsoleCreditsState(connected: nil, organizations: [], selectedID: selectedID)
    }

    func start() {
        refresh(.launch)
        // Each tick only checks the age; requests run every 30 minutes at most.
        timer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(.scheduled) }
        }
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                                 queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(.scheduled) }
        }
    }

    func stop() {
        timer?.invalidate()
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
        task?.cancel()
    }

    /// Starts a refresh when `trigger` calls for one. Without a session, only launch,
    /// the Usage tab and an explicit refresh look in the Keychain.
    func refresh(_ trigger: ConsoleCreditsState.Trigger) {
        guard task == nil else { return }
        if state.connected == true {
            guard state.shouldRefresh(trigger, now: .now) else { return }
        } else if ![.launch, .usageTab, .manual].contains(trigger) {
            return
        }
        let generation = generation
        task = Task { [weak self] in
            await self?.run(generation)
            if self?.generation == generation { self?.task = nil }
        }
    }

    private func run(_ generation: Int) async {
        let stored: String?
        do { stored = try await secrets.key(for: Self.keychainAccount) }
        catch {
            // A locked or unreadable Keychain says nothing about the session; try again later.
            if state.connected == nil { state.connected = false }
            return
        }
        guard generation == self.generation else { return }
        guard let stored, let session = try? ConsoleSession(parsing: stored) else {
            if state.connected != false {
                cache.remove()
                state = ConsoleCreditsState(connected: false, organizations: [], selectedID: state.selectedID)
            }
            return
        }
        var next = state
        if next.connected != true {
            next = ConsoleCreditsState(connected: true, organizations: cache.load(), selectedID: state.selectedID)
        }
        next.refreshing = true
        state = next
        let outcome: Result<[ConsoleCredits], ConsoleCreditsError>
        do { outcome = .success(try await client.fetch(session: session)) }
        catch is CancellationError {
            if generation == self.generation { state.refreshing = false }
            return
        } catch {
            outcome = .failure(error as? ConsoleCreditsError ?? .network)
        }
        guard generation == self.generation else { return }
        next = state
        switch outcome {
        case .success(let credits):
            next.organizations = credits
            next.error = nil
            try? cache.save(credits)
        case .failure(let error):
            next.error = error
        }
        next.lastAttempt = .now
        next.refreshing = false
        state = next
    }

    /// Checks `input` against the Console and saves it only when it reads a balance.
    func connect(_ input: String) async throws {
        let session = try ConsoleSession(parsing: input)
        let credits = try await client.fetch(session: session)
        do { try await secrets.setKey(session.value, for: Self.keychainAccount) }
        catch { throw ConsoleCreditsMonitorError.keychain }
        generation += 1
        task?.cancel()
        task = nil
        try? cache.save(credits)
        state = ConsoleCreditsState(connected: true, organizations: credits, selectedID: state.selectedID, lastAttempt: .now)
    }

    /// Removes the session from the Keychain and the cached balance from disk.
    func disconnect() async throws {
        do { try await secrets.setKey(nil, for: Self.keychainAccount) }
        catch { throw ConsoleCreditsMonitorError.keychain }
        generation += 1
        task?.cancel()
        task = nil
        cache.remove()
        state = ConsoleCreditsState(connected: false, organizations: [], selectedID: state.selectedID)
    }

    /// Shows `id`'s credits; nil shows the organization holding the most.
    func select(_ id: String?) {
        state.selectedID = id
    }
}

enum ConsoleCreditsMonitorError: LocalizedError {
    case keychain
    var errorDescription: String? { "Could not access the Claude Console session in the login Keychain." }
}
