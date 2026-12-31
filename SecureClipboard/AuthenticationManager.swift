import AppKit
import LocalAuthentication

final class AuthenticationManager {
    /// Choices for the "Lock After" menu. `nil` means only when the Mac locks or sleeps.
    static let lockOptions: [(title: String, seconds: TimeInterval?)] = [
        ("Immediately", 0),
        ("1 Minute", 60),
        ("5 Minutes", 5 * 60),
        ("15 Minutes", 15 * 60),
        ("1 Hour", 60 * 60),
        ("Only When the Mac Locks or Sleeps", nil),
    ]
    private static let lockTimeoutKey = "lockTimeout"
    private static let defaultLockTimeout: TimeInterval = 5 * 60

    /// Unlocked means the vault's key is in memory; locking drops it.
    var isAuthenticated: Bool { vault.isUnlocked }

    private let vault: Vault
    /// The Touch ID prompt being shown, if any.
    private var pendingContext: LAContext?
    private var lastUsed = Date()
    private var idleTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    /// Idle time before Touch ID is needed again: 0 = every time, nil = never
    /// (still locks with the screen and on sleep). Saved between launches.
    var lockTimeout: TimeInterval? {
        get {
            guard let stored = UserDefaults.standard.object(forKey: Self.lockTimeoutKey) as? Double else {
                return Self.defaultLockTimeout
            }
            return stored < 0 ? nil : stored
        }
        set {
            UserDefaults.standard.set(newValue ?? -1, forKey: Self.lockTimeoutKey)
            noteActivity()
        }
    }

    /// Call whenever the history is used, to restart the idle countdown.
    func noteActivity() {
        lastUsed = Date()
        idleTimer?.invalidate()
        idleTimer = nil
        guard isAuthenticated, let timeout = lockTimeout else { return }
        // "Immediately" locks when the menu closes; the minute is for when
        // the menu never opened after unlocking.
        let timer = Timer.scheduledTimer(withTimeInterval: timeout > 0 ? timeout : 60, repeats: false) { [weak self] _ in
            self?.logout()
        }
        timer.tolerance = 5
        idleTimer = timer
    }

    /// Locks if the history has been idle for longer than `lockTimeout`.
    /// Checked whenever the menu is about to open, in case the timer is late.
    func lockIfIdle() {
        guard isAuthenticated, let timeout = lockTimeout, timeout > 0 else { return }
        if Date().timeIntervalSince(lastUsed) >= timeout { logout() }
    }

    init(vault: Vault) {
        self.vault = vault
        // Lock whenever the screen locks or the Mac goes to sleep.
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in self?.logout() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.logout() })
    }

    deinit {
        idleTimer?.invalidate()
        observers.forEach {
            DistributedNotificationCenter.default().removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
    }

    /// Uses Touch ID when available and falls back to the account password.
    /// Retry limits and lockout are enforced by the system, which (unlike an
    /// in-app counter) survive restarting the app. The Secure Enclave checks the
    /// result itself before releasing the key, so it can't be skipped by
    /// changing this app's state.
    func authenticate(completion: ((Bool) -> Void)? = nil) {
        if isAuthenticated { completion?(true); return }
        guard pendingContext == nil else { return }

        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            showError(error?.localizedDescription ?? "Authentication isn't available on this Mac.")
            completion?(false)
            return
        }

        let lockedKey: Vault.LockedKey
        let accessControl: SecAccessControl
        do {
            lockedKey = try vault.lockedKey()
            accessControl = try EnclaveRootKey.accessControl()
        } catch {
            showError(error.localizedDescription)
            completion?(false)
            return
        }

        pendingContext = context
        context.evaluateAccessControl(accessControl, operation: .useKeyKeyExchange,
                                      localizedReason: "access your clipboard history") { [weak self] success, error in
            // Still off the main thread, which the Enclave would otherwise block.
            let result = Result {
                guard success else { throw error ?? LAError(.authenticationFailed) }
                return try lockedKey.unwrap(context: context)
            }
            DispatchQueue.main.async {
                context.invalidate()
                // The Mac may have locked in the meantime; then stay locked.
                guard let self, self.pendingContext === context else {
                    completion?(false)
                    return
                }
                self.pendingContext = nil
                switch result {
                case .success(let key):
                    self.vault.unlock(with: key)
                    self.noteActivity()
                    completion?(true)
                case .failure(let error):
                    if !Self.isCancellation(error) { self.showError(error.localizedDescription) }
                    completion?(false)
                }
            }
        }
    }

    func logout() {
        pendingContext?.invalidate()
        pendingContext = nil
        idleTimer?.invalidate()
        idleTimer = nil
        vault.lock()
    }

    private static func isCancellation(_ error: Error) -> Bool {
        guard let laError = error as? LAError else { return false }
        return [.userCancel, .appCancel, .systemCancel].contains(laError.code)
    }

    private func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Couldn't unlock Secure Clipboard"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
