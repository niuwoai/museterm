import Combine
import Foundation

/// Owns the settings-level state for mobile access. Pairing tokens
/// and certificate DER stay in memory only; they are never persisted, printed
/// or included in error messages.
@MainActor
final class MobileLANGatewayManager: ObservableObject {
    enum Phase: Equatable {
        case disabled
        case probing
        case ready
        case startingDaemon
        case starting
        case running
        case failed
    }

    static let shared = MobileLANGatewayManager()

    @Published private(set) var phase: Phase = .disabled
    @Published private(set) var mode: MobileLANAccessMode
    @Published private(set) var probe: MobileLANProbe?
    @Published private(set) var addresses: [MobileLANInterfaceAddress] = []
    @Published private(set) var baseURL: String?
    @Published private(set) var pairing: MobileLANPairingPayload?
    @Published private(set) var workspaces: [MobileLANWorkspace] = []
    @Published private(set) var sessions: [MobileLANSession] = []
    @Published private(set) var devices: [MobileLANDevice] = []
    @Published private(set) var error: MobileLANGatewayError?
    @Published private(set) var isManaging = false
    @Published private(set) var lastRefreshedAt: Date?

    @Published var workspaceID = ""
    @Published var grantDeviceID = "" {
        didSet { if oldValue != grantDeviceID { loadSelectedSendPermission() } }
    }
    @Published var grantSessionID = "" {
        didSet { if oldValue != grantSessionID { loadSelectedSendPermission() } }
    }
    @Published var grantSend = false

    @Published var willdeepPath: String {
        didSet {
            defaults.set(willdeepPath, forKey: Keys.willdeepPath)
            if !isEnabled && phase != .startingDaemon {
                probeToken = UUID()
                probe = nil
                phase = .disabled
            }
        }
    }

    @Published var bindAddress: String {
        didSet { defaults.set(bindAddress, forKey: Keys.bindAddress) }
    }

    @Published var port: Int {
        didSet { defaults.set(port, forKey: Keys.port) }
    }

    private enum Keys {
        static let willdeepPath = "mobileLAN.willdeepPath"
        static let bindAddress = "mobileLAN.bindAddress"
        static let port = "mobileLAN.port"
    }

    private let defaults: UserDefaults
    private let probeService: MobileLANProbeService
    private let listAddresses: () -> [MobileLANInterfaceAddress]
    private let worker = DispatchQueue(label: "im.some.museterm.mobile-lan.probe", qos: .userInitiated)
    private var gateway: MobileLANGatewayProcess?
    private var mobileToolAccessActive = false
    private var probeToken = UUID()
    @Published private var isStopping = false

    init(
        defaults: UserDefaults = .standard,
        probeService: MobileLANProbeService? = nil,
        initialMode: MobileLANAccessMode = .internet,
        listAddresses: @escaping () -> [MobileLANInterfaceAddress] = MobileLANNetworkInterfaces.systemPrivateIPv4Addresses
    ) {
        self.defaults = defaults
        mode = initialMode
        self.probeService = probeService ?? MobileLANProbeService()
        self.listAddresses = listAddresses
        willdeepPath = defaults.string(forKey: Keys.willdeepPath) ?? ""
        bindAddress = defaults.string(forKey: Keys.bindAddress) ?? ""
        port = defaults.object(forKey: Keys.port) as? Int ?? MobileLANProtocol.defaultPort
        addresses = listAddresses()
    }

    // MARK: - Derived UI state

    var isEnabled: Bool {
        phase == .running || phase == .starting
    }

    var isChangingProcess: Bool {
        phase == .probing || phase == .startingDaemon || phase == .starting || isStopping
    }

    var isBusy: Bool { isChangingProcess || isManaging }

    var canChangeMode: Bool { gateway == nil && !isChangingProcess }

    func selectMode(_ mode: MobileLANAccessMode) {
        guard mode != self.mode, canChangeMode else { return }
        self.mode = mode
        refreshProbe()
    }

    var canStartDaemon: Bool {
        !isEnabled && !isChangingProcess && probe?.canStartDaemon == true
    }

    var hasSelectedWorkspace: Bool {
        workspaces.contains { $0.id == workspaceID }
    }

    var selectedAddressIsAvailable: Bool {
        !bindAddress.isEmpty && addresses.contains { $0.address == bindAddress }
    }

    // MARK: - Environment / probe

    func refreshEnvironment() {
        addresses = listAddresses()
    }

    /// Read-only. Never launches the gateway or the Daemon.
    func refreshProbe(completion: (() -> Void)? = nil) {
        guard !isEnabled, !isChangingProcess else {
            completion?()
            return
        }
        refreshEnvironment()
        let token = UUID()
        probeToken = token
        phase = .probing
        error = nil
        let path = willdeepPath
        let mode = self.mode
        let service = probeService
        worker.async { [weak self] in
            let result = service.probe(userPath: path, mode: mode)
            DispatchQueue.main.async {
                guard let self, self.probeToken == token else { return }
                self.applyProbe(result)
                completion?()
            }
        }
    }

    func startDaemon() {
        guard canStartDaemon, let probe else { return }
        let token = UUID()
        probeToken = token
        phase = .startingDaemon
        error = nil
        let path = willdeepPath
        let mode = self.mode
        let service = probeService
        worker.async { [weak self] in
            let start = service.startDaemon(from: probe, userPath: path)
            let refreshedProbe: MobileLANProbe?
            if case .success = start {
                refreshedProbe = service.probe(userPath: path, mode: mode)
            } else {
                refreshedProbe = nil
            }
            DispatchQueue.main.async {
                guard let self, self.probeToken == token else { return }
                guard self.willdeepPath == path else {
                    self.probe = nil
                    self.phase = .disabled
                    return
                }
                if let refreshedProbe {
                    self.applyProbe(refreshedProbe)
                } else if case .failure(let error) = start {
                    self.probe = nil
                    self.phase = .disabled
                    self.error = error
                }
            }
        }
    }

    private func applyProbe(_ result: MobileLANProbe) {
        probe = result
        phase = result.isReady ? .ready : .disabled
        error = probeError(for: result)
    }

    // MARK: - Enable / disable

    /// The toggle is the explicit consent. Enabling probes first and only then
    /// starts the gateway; a failed probe leaves the gateway stopped.
    func setEnabled(_ enabled: Bool) {
        if enabled {
            enable()
        } else {
            disable()
        }
    }

    func enable() {
        guard !isEnabled, !isChangingProcess else { return }
        error = nil
        refreshEnvironment()

        if let validationError = launchValidationError {
            error = validationError
            phase = .disabled
            return
        }

        let token = UUID()
        probeToken = token
        phase = .probing
        let path = willdeepPath
        let mode = self.mode
        let service = probeService
        worker.async { [weak self] in
            let result = service.probe(userPath: path, mode: mode)
            DispatchQueue.main.async {
                guard let self, self.probeToken == token else { return }
                self.probe = result
                guard result.isReady, let executablePath = result.executablePath else {
                    self.error = self.probeError(for: result) ?? .local(.probeFailed)
                    self.phase = .disabled
                    return
                }
                self.startGateway(executablePath: executablePath)
            }
        }
    }

    func disable() {
        guard phase != .startingDaemon, !isStopping else { return }
        probeToken = UUID()
        error = nil
        clearSensitiveState()
        revokeMobileToolAccess()
        phase = .disabled
        stopGateway()
    }

    private func stopGateway() {
        guard let gateway else { return }
        isStopping = true
        gateway.stop { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.gateway === gateway else { return }
                self.gateway = nil
                self.isStopping = false
            }
        }
    }

    /// Called from application termination. Closing stdin makes the gateway
    /// invalidate all temporary pairings immediately.
    func shutdown() {
        isStopping = true
        probeToken = UUID()
        revokeMobileToolAccess()
        gateway?.shutdown()
        gateway = nil
        clearSensitiveState()
        phase = .disabled
    }

    // MARK: - Requests

    func refreshAll() {
        guard beginManagement() else { return }
        refreshCatalog { self.isManaging = false }
    }

    func refreshDevices() {
        refreshAll()
    }

    func refreshPairing() {
        guard beginManagement() else { return }
        fetchPairing { self.isManaging = false }
    }

    func createSession() {
        guard hasSelectedWorkspace, beginManagement() else { return }
        perform(MobileLANGatewayRequest(action: .create, workspaceID: workspaceID)) { result in
            let created = self.decode(MobileLANCreatedSessionPayload.self, from: result)
            if created?.sessionID.isEmpty == true { self.error = .malformedReply }
            // Even a lost reply can have created a session. Refresh the list
            // once so it can be selected without resending the create action.
            self.refreshCatalog(selectingSessionID: created?.sessionID) { self.isManaging = false }
        }
    }

    /// Adds or updates just the selected session's authorization.
    func grant() {
        guard sessions.contains(where: { $0.id == grantSessionID }) else { return }
        changeDeviceAccess(MobileLANGatewayRequest(
            action: .grant, deviceID: grantDeviceID, sessionID: grantSessionID, send: grantSend
        ))
    }

    func grantCreate(deviceID: String) {
        guard hasSelectedWorkspace else { return }
        changeDeviceAccess(MobileLANGatewayRequest(action: .grantCreate, deviceID: deviceID, workspaceID: workspaceID))
    }

    func revokeCreate(deviceID: String) {
        changeDeviceAccess(MobileLANGatewayRequest(action: .revokeCreate, deviceID: deviceID))
    }

    func unshare(deviceID: String, sessionID: String) {
        guard !sessionID.isEmpty else { return }
        changeDeviceAccess(MobileLANGatewayRequest(action: .unshare, deviceID: deviceID, sessionID: sessionID))
    }

    func revoke(deviceID: String) {
        changeDeviceAccess(MobileLANGatewayRequest(action: .revoke, deviceID: deviceID))
    }

    private func beginManagement() -> Bool {
        guard phase == .running, !isManaging else { return false }
        isManaging = true
        error = nil
        return true
    }

    private func changeDeviceAccess(_ request: MobileLANGatewayRequest) {
        guard devices.contains(where: { $0.id == request.deviceID }), beginManagement() else { return }
        perform(request) { result in
            if case .failure(let error) = result { self.error = error }
            self.refreshCatalog { self.isManaging = false }
        }
    }

    // MARK: - Internals

    var launchValidationError: MobileLANGatewayError? {
        guard mode == .lan else { return nil }
        return MobileLANLaunchValidation.validationError(address: bindAddress, port: port)
            ?? (selectedAddressIsAvailable ? nil : .local(.bindAddressNotPrivate))
    }

    private func startGateway(executablePath: String) {
        let control: (stateDirectory: URL, helper: URL)?
        if mode == .internet {
            do {
                let root = TerminalToolPaths.rootDirectory.deletingLastPathComponent()
                    .appendingPathComponent("Mobile Control", isDirectory: true)
                control = try MuseTermCLIInstaller.prepareMobileControl(at: root)
                // An explicit enable is the only action that creates this separate keychain identity.
                _ = try TerminalToolAccess.pair(clientID: TerminalToolAccess.mobileControlClientID)
                mobileToolAccessActive = true
            } catch {
                revokeMobileToolAccess()
                self.error = .local(.launchFailed)
                phase = .failed
                return
            }
        } else {
            control = nil
        }
        let configuration = MobileLANGatewayProcess.Configuration(
            executableURL: URL(fileURLWithPath: executablePath),
            bindAddress: bindAddress,
            port: port,
            mode: mode,
            controlStateDirectory: control?.stateDirectory,
            controlMCPHelper: control?.helper
        )
        if let validationError = launchValidationError ?? configuration.validationError {
            revokeMobileToolAccess()
            error = validationError
            phase = .disabled
            return
        }
        launch(configuration: configuration)
    }

    private func revokeMobileToolAccess() {
        guard mobileToolAccessActive else { return }
        mobileToolAccessActive = false
        TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID)
    }

    private func launch(configuration: MobileLANGatewayProcess.Configuration) {
        clearSensitiveState()
        isStopping = false
        phase = .starting
        let gateway = MobileLANGatewayProcess(configuration: configuration)
        self.gateway = gateway
        gateway.onExit = { [weak self, weak gateway] status in
            DispatchQueue.main.async {
                guard let gateway else { return }
                self?.handleGatewayExit(gateway, status: status)
            }
        }
        gateway.start { [weak self] result in
            DispatchQueue.main.async {
                self?.handleStartResult(gateway, result: result)
            }
        }
    }

    private func handleStartResult(
        _ gateway: MobileLANGatewayProcess,
        result: Result<String, MobileLANGatewayError>
    ) {
        guard self.gateway === gateway, phase == .starting else {
            if case .success = result { gateway.stop() }
            return
        }
        switch result {
        case .success(let baseURL):
            self.baseURL = baseURL
            phase = .running
            guard beginManagement() else { return }
            refreshCatalog {
                self.fetchPairing { self.isManaging = false }
            }
        case .failure(let error):
            revokeMobileToolAccess()
            self.error = error
            phase = .failed
            stopGateway()
        }
    }

    private func handleGatewayExit(_ gateway: MobileLANGatewayProcess, status: Int32) {
        guard self.gateway === gateway else { return }
        self.gateway = nil
        revokeMobileToolAccess()
        clearSensitiveState()
        let wasStopping = isStopping
        isStopping = false
        if phase != .failed { phase = .disabled }
        if !wasStopping, error == nil {
            error = .local(.gatewayStopped)
        }
    }

    private func clearSensitiveState() {
        pairing = nil
        workspaces = []
        sessions = []
        devices = []
        baseURL = nil
        workspaceID = ""
        grantDeviceID = ""
        grantSessionID = ""
        grantSend = false
        isManaging = false
        lastRefreshedAt = nil
    }

    private func refreshCatalog(selectingSessionID: String? = nil, completion: @escaping () -> Void) {
        if mode == .internet {
            perform(MobileLANGatewayRequest(action: .devices)) { result in
                if let catalog = self.decode(MobileLANDevicesPayload.self, from: result) {
                    self.devices = catalog.devices
                }
                self.lastRefreshedAt = Date()
                completion()
            }
            return
        }
        perform(MobileLANGatewayRequest(action: .workspaces)) { result in
            self.workspaces = self.decode(MobileLANWorkspacesPayload.self, from: result)?.workspaces ?? []
            self.perform(MobileLANGatewayRequest(action: .sessions)) { result in
                if let catalog = self.decode(MobileLANSessionsPayload.self, from: result) {
                    self.sessions = catalog.sessions
                }
                self.perform(MobileLANGatewayRequest(action: .devices)) { result in
                    if let catalog = self.decode(MobileLANDevicesPayload.self, from: result) {
                        self.devices = catalog.devices
                    }
                    if let selectingSessionID, self.sessions.contains(where: { $0.id == selectingSessionID }) {
                        self.grantSessionID = selectingSessionID
                    }
                    self.normalizeSelections()
                    self.lastRefreshedAt = Date()
                    completion()
                }
            }
        }
    }

    private func fetchPairing(completion: @escaping () -> Void) {
        // The gateway may have replaced the code even if the reply is lost.
        pairing = nil
        perform(MobileLANGatewayRequest(action: .pair)) { result in
            if let payload = self.decode(MobileLANPairingPayload.self, from: result) {
                if payload.isValid, self.acceptsPairing(payload) {
                    self.pairing = payload
                } else if self.error == nil {
                    self.error = .local(.invalidPairing)
                }
            }
            completion()
        }
    }

    private func acceptsPairing(_ payload: MobileLANPairingPayload) -> Bool {
        Self.acceptsPairing(payload, mode: mode, baseURL: baseURL)
    }

    nonisolated static func acceptsPairing(
        _ payload: MobileLANPairingPayload,
        mode: MobileLANAccessMode,
        baseURL: String?
    ) -> Bool {
        switch mode {
        case .lan:
            return !payload.hasRelayFields
        case .internet:
            guard let baseURL,
                  let gatewayPort = MobileLANAccessMode.internetGatewayURL(baseURL)?.port,
                  gatewayPort == URL(string: payload.baseURL)?.port else {
                return false
            }
            return MobileLANQRCode.content(for: payload, mode: .internet) != nil
        }
    }

    private func decode<Payload: Decodable>(
        _ type: Payload.Type,
        from result: Result<Data, MobileLANGatewayError>
    ) -> Payload? {
        switch result {
        case .success(let data):
            if let payload = try? JSONDecoder().decode(type, from: data) { return payload }
            if error == nil { error = .malformedReply }
        case .failure(let failure):
            if error == nil { error = failure }
        }
        return nil
    }

    private func perform(
        _ request: MobileLANGatewayRequest,
        completion: @escaping (Result<Data, MobileLANGatewayError>) -> Void
    ) {
        guard let gateway, phase == .running else { return }
        gateway.request(request) { [weak self, weak gateway] result in
            DispatchQueue.main.async {
                guard let self, let gateway, self.gateway === gateway, self.phase == .running else { return }
                completion(result)
            }
        }
    }

    private func normalizeSelections() {
        if !hasSelectedWorkspace { workspaceID = "" }
        if !devices.contains(where: { $0.id == grantDeviceID }) {
            grantDeviceID = devices.first?.id ?? ""
        }
        if !sessions.contains(where: { $0.id == grantSessionID }) {
            grantSessionID = sessions.first?.id ?? ""
        }
        loadSelectedSendPermission()
    }

    private func loadSelectedSendPermission() {
        grantSend = devices.first { $0.id == grantDeviceID }?
            .grants.first { $0.sessionID == grantSessionID }?.canSend ?? false
    }

    private func probeError(for probe: MobileLANProbe) -> MobileLANGatewayError? {
        switch probe.availability {
        case .ready:
            return nil
        case .missingExecutable:
            return .local(.executableMissing)
        case .unsupportedGateway:
            return .local(mode == .internet ? .internetGatewayUnsupported : .gatewayUnsupported)
        case .daemonStopped:
            return .local(.daemonStopped)
        case .probeFailed:
            return .local(.probeFailed)
        }
    }
}
