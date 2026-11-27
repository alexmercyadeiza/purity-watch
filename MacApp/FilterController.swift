import Foundation
import AppKit
import NetworkExtension
import SystemExtensions
import ServiceManagement

final class FilterController: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    static let shared = FilterController()
    let notifications = UpdateNotifications()
    @Published var protectedPINStatus: ProtectionStatus?
    private var protectionRequestPending = false
    private var protectionRevision = 0
    private var protectionWasHealthy = UserDefaults.standard.bool(forKey: "protectionPreviouslyEnabled.v1")
    private var protectionAlertSent = false
    var unlockedServiceIDs: Set<String> { Set(protectedPINStatus?.unlockedServices ?? []) }
    var blockedServiceCount: Int { ServiceCatalog.optionalIDs.subtracting(unlockedServiceIDs).count }
    var canManageServices: Bool {
        protectedPINStatus?.configured == true && protectedPINStatus?.error == nil &&
        protectedPINStatus?.serviceError == nil && !busy && !needsPolicyUpdate
    }
    var protectionPaused: Bool { protectedPINStatus?.paused == true }
    var pinEnforcementText: String {
        if let error = protectedPINStatus?.error { return error }
        return protectedPINStatus?.configured == true ? "PIN enforced by background service" : "Securing PIN in background service…"
    }
    @Published var feedStatus: FeedStatus?
    @Published var feedStatusMessage = "Checking automatic updates…"
    private var feedRequestPending = false
    @Published var configurationEnabled: Bool?
    @Published var extensionEnabled: Bool?
    @Published var needsPolicyUpdate = false
    @Published var busy = false
    @Published var pinReady = false
    @Published var pinStorageAvailable = true
    @Published var showPINPrompt = false
    @Published var message: String?
    @Published var loginStatus = "Menu bar app will launch at login after PIN setup."
    var openDashboard: (() -> Void)?
    private let vault = PINVault()
    private let extensionID = "dev.puritywatch.mac.filter"
    private var propertyRequest: OSSystemExtensionRequest?
    private var activationRequest: OSSystemExtensionRequest?
    private var refreshing = false
    private var didTryLogin = false
    private var backgroundRefreshTimer: Timer?

    var protectionEnabled: Bool { configurationEnabled == true && extensionEnabled == true &&
        protectedPINStatus?.paused == false && feedStatus?.running == true }
    var headline: String {
        if busy { return "Updating protection…" }
        if configurationEnabled == true && needsPolicyUpdate { return "Protection update ready" }
        if protectionPaused { return "Protection paused with PIN" }
        if protectionEnabled { return "Protection enabled" }
        if configurationEnabled == true { return "Protection needs attention" }
        if configurationEnabled == false { return "Protection is off" }
        return "Checking protection…"
    }
    var statusDetail: String {
        if needsPolicyUpdate { return "The previous filter is still running. Apply the update to enable background PIN enforcement." }
        if protectionPaused { return "Blocking is paused. Resume it here; restarting the filter or Mac also resumes blocking. SafeSearch routing remains on." }
        if protectionEnabled { return "macOS reports the filter and system extension enabled. Closing this window keeps blocking on." }
        if configurationEnabled == true { return "Waiting for the running filter and background service to confirm protection. Check macOS approval or refresh status." }
        if configurationEnabled == false { return "Activate protection to block adult domains across browsers." }
        return "Reading the filter configuration and system extension status from macOS."
    }

    override init() {
        super.init()
        reloadPIN()
        if pinReady { registerAtLogin() }
        // Keep menu-bar status current even when the dashboard never opens.
        backgroundRefreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
            self?.notifications.requestPermission()
        }
    }
    private func reloadPIN() {
        if protectedPINStatus?.configured == true {
            pinReady = true; pinStorageAvailable = protectedPINStatus?.error == nil; return
        }
        do { pinReady = try vault.isConfigured() || UserDefaults.standard.bool(forKey: "protectedPINMigrated.v1"); pinStorageAvailable = true }
        catch { pinStorageAvailable = false; message = error.localizedDescription }
    }
    func savePIN(_ pin: String) throws {
        try vault.setPIN(pin)
        reloadPIN()
        message = nil
        registerAtLogin()
    }
    private func registerAtLogin() {
        do {
            let status = SMAppService.mainApp.status
            if status != .enabled && status != .requiresApproval && !didTryLogin {
                didTryLogin = true
                try SMAppService.mainApp.register()
            }
            switch SMAppService.mainApp.status {
            case .enabled: loginStatus = "Menu bar app launches automatically at login."
            case .requiresApproval: loginStatus = "Allow Purity Watch in macOS Login Items to launch the shield at login."
            default: loginStatus = "Launch at login is not enabled in macOS. The filter runs separately."
            }
        } catch { loginStatus = "Launch at login could not be enabled: \(error.localizedDescription)" }
    }
    func refresh() {
        notifications.refreshPermission()
        refreshFeeds()
        refreshProtectedPIN()
        guard !busy, !refreshing else { return }
        refreshing = true
        reloadPIN()
        if pinReady { registerAtLogin() }
        NEFilterManager.shared().loadFromPreferences { error in
            DispatchQueue.main.async {
                if let error {
                    self.configurationEnabled = nil
                    self.message = "Cannot read filter status: \(error.localizedDescription)"
                    self.refreshing = false
                    return
                }
                let manager = NEFilterManager.shared()
                self.configurationEnabled = manager.providerConfiguration?.filterDataProviderBundleIdentifier == self.extensionID && manager.isEnabled
                let request = OSSystemExtensionRequest.propertiesRequest(forExtensionWithIdentifier: self.extensionID, queue: .main)
                self.propertyRequest = request
                request.delegate = self
                OSSystemExtensionManager.shared.submitRequest(request)
            }
        }
    }
    func refreshFeeds(checkNow: Bool = false) {
        guard !feedRequestPending else { return }
        feedRequestPending = true
        let connection = NSXPCConnection(machServiceName: FeedIPC.service, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: FeedServiceProtocol.self)
        connection.setCodeSigningRequirement(FeedIPC.requirement("dev.puritywatch.mac.filter"))
        connection.resume()
        var finished = false
        let finish: (Data?) -> Void = { data in
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                self.feedRequestPending = false
                connection.invalidate()
                if let data, let status = try? JSONDecoder().decode(FeedStatus.self, from: data) {
                    self.feedStatus = status
                    self.notifications.observe(status)
                    self.feedStatusMessage = status.running ? "Automatic updates every 24 hours" : "Updates resume when protection is active."
                } else {
                    self.feedStatus = nil
                    self.feedStatusMessage = "Update status unavailable. The filter may need activation or an app update."
                }
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in finish(nil) } as? FeedServiceProtocol
        if checkNow {
            proxy?.checkNow { proxy?.status(reply: { finish($0) }) }
        } else { proxy?.status(reply: { finish($0) }) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if !finished { finish(nil) } }
    }

    func presentDeactivation() {
        openDashboard?()
        reloadPIN()
        if pinReady && pinStorageAvailable { showPINPrompt = true }
        else { message = "Set your PIN before deactivating. Closing the window leaves protection on." }
    }
    func deactivate(pin: String, completion: @escaping (Result<Void, Error>) -> Void) {
        guard !busy else { return }
        guard protectedPINStatus?.configured == true else {
            completion(.failure(NSError(domain: "PurityWatch", code: 8,
                userInfo: [NSLocalizedDescriptionKey: "Background PIN enforcement is not ready. Apply the update and refresh status."]))); return
        }
        busy = true
        protectionCommand({ proxy, finish in proxy.pauseProtection(pin, reply: finish) }) { error in
            self.busy = false
            if let error { completion(.failure(error)) }
            else {
                self.protectedPINStatus = ProtectionStatus(configured: true, paused: true, error: nil, unlockedServices: self.protectedPINStatus?.unlockedServices ?? [])
                completion(.success(()))
            }
            self.refresh()
        }
    }
    func setServiceBlocked(_ service: ServiceDefinition, blocked: Bool, pin: String = "",
                           completion: @escaping (Result<Void, Error>) -> Void) {
        guard canManageServices, service.canUnlock else {
            completion(.failure(ServiceUIError("Service settings are unavailable. Refresh status or apply the filter update."))); return
        }
        busy = true
        protectionCommand({ proxy, finish in
            proxy.setServiceBlocked(service.id, blocked: blocked, pin: pin, reply: finish)
        }) { error in
            self.busy = false
            if let error { completion(.failure(error)) }
            else {
                var ids = self.unlockedServiceIDs
                if blocked { ids.remove(service.id) } else { ids.insert(service.id) }
                self.protectedPINStatus?.unlockedServices = ids.sorted()
                completion(.success(()))
            }
            self.refresh()
        }
    }
    private func resumeBlocking() {
        busy = true
        protectionCommand({ proxy, finish in proxy.resumeProtection { finish(nil) } }) { error in
            self.busy = false
            if let error { self.message = error.localizedDescription }
            else { self.protectedPINStatus = ProtectionStatus(configured: true, paused: false, error: nil, unlockedServices: self.protectedPINStatus?.unlockedServices ?? []) }
            self.refresh()
        }
    }
    private func protectionCommand(_ action: @escaping (FeedServiceProtocol, @escaping (String?) -> Void) -> Void,
                                   completion: @escaping (Error?) -> Void) {
        protectionRevision += 1
        let connection = protectionConnection()
        var finished = false
        let finish: (String?) -> Void = { error in
            DispatchQueue.main.async {
                guard !finished else { return }; finished = true
                connection.invalidate()
                completion(error.map { NSError(domain: "PurityWatch", code: 8,
                    userInfo: [NSLocalizedDescriptionKey: $0]) })
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            finish("Cannot reach protected PIN service. Protection was not intentionally changed; refresh status.")
        } as? FeedServiceProtocol
        if let proxy { action(proxy, finish) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            if !finished { finish("Protected PIN service did not respond. Refresh protection status.") }
        }
    }
    private func protectionConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(machServiceName: FeedIPC.service, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: FeedServiceProtocol.self)
        connection.setCodeSigningRequirement(FeedIPC.requirement("dev.puritywatch.mac.filter"))
        connection.resume()
        return connection
    }
    private func refreshProtectedPIN() {
        guard !protectionRequestPending, !busy else { return }
        protectionRequestPending = true
        let revision = protectionRevision
        let connection = protectionConnection()
        var finished = false
        let finish: (Data?) -> Void = { data in
            DispatchQueue.main.async {
                guard !finished else { return }; finished = true
                self.protectionRequestPending = false
                connection.invalidate()
                guard revision == self.protectionRevision else {
                    self.refreshProtectedPIN(); return
                }
                if let data, let status = try? JSONDecoder().decode(ProtectionStatus.self, from: data) {
                    self.protectedPINStatus = status
                    if status.configured && status.error == nil {
                        UserDefaults.standard.set(true, forKey: "protectedPINMigrated.v1")
                        do { try KeychainPINStorage().removeAfterMigration() }
                        catch { self.message = "Background PIN is secured, but the old Keychain verifier could not be removed." }
                    }
                    if !status.configured && status.error == nil {
                        // Preserve the existing verifier and lockout without ever
                        // showing, logging, or requesting the user's plaintext PIN.
                        do {
                            let record = try self.vault.migrationRecord()
                            self.protectionCommand({ proxy, done in proxy.importPINRecord(record, reply: done) }) { error in
                                if let error { self.message = error.localizedDescription }
                                else { self.refreshProtectedPIN() }
                            }
                        } catch { self.message = "PIN transfer is unavailable. Protection remains on." }
                    }
                    self.reloadPIN()
                } else { self.protectedPINStatus = nil }
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in finish(nil) } as? FeedServiceProtocol
        proxy?.protectionStatus(reply: { finish($0) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if !finished { finish(nil) } }
    }
    private func checkProtectionHealth() {
        // This is a best-effort alert, not an administrator-resistant watchdog.
        guard !busy, !needsPolicyUpdate else { return }
        if configurationEnabled == true && extensionEnabled == true {
            protectionWasHealthy = true
            UserDefaults.standard.set(true, forKey: "protectionPreviouslyEnabled.v1")
            protectionAlertSent = false
        } else if protectionWasHealthy && !protectionAlertSent &&
                    (configurationEnabled == false || extensionEnabled == false) {
            protectionAlertSent = true
            notifications.protectionInterrupted()
        }
    }
    func activate() {
        if protectionPaused && configurationEnabled == true && extensionEnabled == true && !needsPolicyUpdate {
            resumeBlocking(); return
        }
        reloadPIN()
        guard pinReady && pinStorageAvailable, !busy else {
            message = "Set your four-digit PIN before activating protection."
            return
        }
        busy = true
        message = nil
        // No unnecessary extension replacement when the installed provider is enabled.
        if extensionEnabled == true && !needsPolicyUpdate { enableConfiguration(); return }
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: extensionID, queue: .main)
        activationRequest = request
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }
    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        let enabled = properties.filter { $0.bundleIdentifier == extensionID && $0.isEnabled && !$0.isUninstalling }
        extensionEnabled = !enabled.isEmpty
        let embedded = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions/\(extensionID).systemextension")
        let bundledVersion = Bundle(url: embedded)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        needsPolicyUpdate = !enabled.isEmpty && !enabled.contains { $0.bundleVersion == bundledVersion }
        refreshing = false
        propertyRequest = nil
        checkProtectionHealth()
    }
    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        message = "Approve Purity Watch in System Settings → General → Login Items & Extensions."
    }
    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        if request === propertyRequest {
            extensionEnabled = nil; refreshing = false; propertyRequest = nil
            message = "Cannot confirm extension status: \(error.localizedDescription)"
        } else if request === activationRequest {
            activationRequest = nil; busy = false; message = "Activation failed: \(error.localizedDescription)"
        }
    }
    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        if request === propertyRequest { refreshing = false; propertyRequest = nil; return }
        guard request === activationRequest else { return }
        activationRequest = nil
        guard result == .completed else {
            busy = false; message = "Restart required to finish extension activation, then reopen Purity Watch."; return
        }
        enableConfiguration()
    }
    private func enableConfiguration() {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { error in
            if let error { self.finish(error); return }
            if let existing = manager.providerConfiguration, existing.filterDataProviderBundleIdentifier != self.extensionID {
                self.finish(NSError(domain: "PurityWatch", code: 3, userInfo: [NSLocalizedDescriptionKey: "Another filter configuration is present."]))
                return
            }
            let configuration = NEFilterProviderConfiguration()
            configuration.filterSockets = true
            configuration.filterDataProviderBundleIdentifier = self.extensionID
            manager.providerConfiguration = configuration
            manager.localizedDescription = "Purity Watch domain filter"
            manager.isEnabled = true
            manager.saveToPreferences { self.finish($0) }
        }
    }
    private func finish(_ error: Error?) {
        DispatchQueue.main.async {
            self.busy = false
            if let error { self.message = "Configuration failed: \(error.localizedDescription)" }
            else { self.message = nil; self.configurationEnabled = true }
            self.refresh()
        }
    }
}

private struct ServiceUIError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
