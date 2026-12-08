import CryptoKit
import Foundation

nonisolated struct TerminalSecretParameterSpec: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case string, integer, boolean }

    let name: String
    let kind: Kind
    var maxLength: Int? = nil
    var minimum: Int? = nil
    var maximum: Int? = nil

    func validate(_ value: TerminalSecretOperationValue) -> Bool {
        switch (kind, value) {
        case (.string, .string(let text)):
            return !text.isEmpty && text.utf8.count <= (maxLength ?? 256)
                && !text.contains("\0")
        case (.integer, .integer(let number)):
            return number >= (minimum ?? Int.min) && number <= (maximum ?? Int.max)
        case (.boolean, .boolean):
            return true
        default:
            return false
        }
    }
}

nonisolated enum TerminalSecretOperationValue: Codable, Equatable, Sendable {
    case string(String), integer(Int), boolean(Bool)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .boolean(value) }
        else if let value = try? container.decode(Int.self) { self = .integer(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported operation parameter") }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        }
    }

    var jsonObject: Any {
        switch self {
        case .string(let value): return value
        case .integer(let value): return value
        case .boolean(let value): return value
        }
    }
}

nonisolated struct TerminalSecretBindingSlot: Codable, Equatable, Sendable {
    let name: String
    var maxBytes: Int = 16_384
}

nonisolated struct TerminalSecretOperationTemplate: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    let executable: String
    var arguments: [String] = []
    let directory: String
    var timeoutSeconds: Double = 10
    var parameters: [TerminalSecretParameterSpec] = []
    var bindingSlots: [TerminalSecretBindingSlot] = []
    /// nil keeps only the fixed status; otherwise these keys may be projected
    /// from the template's JSON stdout.
    var projectedFields: [String]? = nil
    var version: Int = 1

    var targetSummary: String { "\(name) · \(URL(fileURLWithPath: executable).lastPathComponent)" }

    func validate() throws {
        guard !name.isEmpty, name.count <= 80, !name.contains("\0"),
              executable.hasPrefix("/"), executable.utf8.count < 1_024,
              directory.hasPrefix("/"), directory.utf8.count < 1_024,
              timeoutSeconds.isFinite, timeoutSeconds >= 0.2, timeoutSeconds <= 30,
              arguments.count <= 32,
              arguments.allSatisfy({ !$0.contains("\0") && $0.utf8.count <= 4_096 }),
              parameters.count <= 16, bindingSlots.count <= 8, version >= 1 else {
            throw TerminalSecretOperationError.invalidTemplate
        }
        let parameterNames = parameters.map(\.name)
        guard Set(parameterNames).count == parameterNames.count,
              parameters.allSatisfy({ isValidName($0.name)
                  && ($0.kind != .string || ($0.maxLength ?? 256) > 0 && ($0.maxLength ?? 256) <= 16_384) }) else {
            throw TerminalSecretOperationError.invalidTemplate
        }
        let slotNames = bindingSlots.map(\.name)
        guard Set(slotNames).count == slotNames.count,
              bindingSlots.allSatisfy({ isValidName($0.name) && $0.maxBytes > 0 && $0.maxBytes <= 16_384 }) else {
            throw TerminalSecretOperationError.invalidTemplate
        }
        if let projectedFields {
            guard !projectedFields.isEmpty, projectedFields.count <= 16,
                  Set(projectedFields).count == projectedFields.count,
                  projectedFields.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else {
                throw TerminalSecretOperationError.invalidTemplate
            }
        }
    }

    func validate(parameters values: [String: TerminalSecretOperationValue],
                  bindings: [String: UUID]) throws {
        try validate()
        let declared = Dictionary(uniqueKeysWithValues: parameters.map { ($0.name, $0) })
        guard Set(values.keys) == Set(declared.keys) else { throw TerminalSecretOperationError.invalidParameters }
        for (name, value) in values {
            guard declared[name]?.validate(value) == true else {
                throw TerminalSecretOperationError.invalidParameters
            }
        }
        guard Set(bindings.keys) == Set(bindingSlots.map(\.name)) else {
            throw TerminalSecretOperationError.invalidBinding
        }
    }

    private func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 32 else { return false }
        return name.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || [45, 95].contains($0) }
    }
}

nonisolated enum TerminalSecretOperationError: String, Error, Equatable, Sendable {
    case invalidTemplate = "invalid_template"
    case invalidParameters = "invalid_parameters"
    case invalidBinding = "invalid_binding"
    case denied
    case expired
    case stale
    case protectedChannelUnavailable = "protected_channel_unavailable"
    case executionFailed = "execution_failed"
    case outputRejected = "output_rejected"
    case secretUnavailable = "secret_unavailable"
}

nonisolated struct TerminalSecretUseApproval: Equatable, Sendable {
    let operationID: UUID
    let templateName: String
    let targetSummary: String
    let tabTitle: String
}

nonisolated struct TerminalSecretUseOutcome: Equatable, Sendable {
    let operationID: UUID
    let status: String
    var fields: [String: TerminalRuntimeProtectedValue]? = nil
}

/// Local-only template registry. Nothing here is writable through MCP.
nonisolated final class TerminalSecretOperationRegistry {
    private static let maximumFileBytes = 256 * 1_024
    private static let lock = NSLock()
    private let file: URL

    init(directory: URL = TerminalToolPaths.rootDirectory) {
        file = directory.appendingPathComponent("secret-operation-templates.json")
    }

    func templates() throws -> [TerminalSecretOperationTemplate] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.maximumFileBytes + 1),
              data.count <= Self.maximumFileBytes else {
            throw TerminalSecretOperationError.invalidTemplate
        }
        let decoded = try JSONDecoder().decode([TerminalSecretOperationTemplate].self, from: data)
        guard decoded.count <= 64, Set(decoded.map(\.id)).count == decoded.count else {
            throw TerminalSecretOperationError.invalidTemplate
        }
        try decoded.forEach { try $0.validate() }
        return decoded
    }

    func template(id: UUID) throws -> TerminalSecretOperationTemplate? {
        try templates().first { $0.id == id }
    }

    /// Only a local user action calls this; MCP never edits templates.
    func save(_ templates: [TerminalSecretOperationTemplate]) throws {
        guard templates.count <= 64 else { throw TerminalSecretOperationError.invalidTemplate }
        try templates.forEach { try $0.validate() }
        let data = try JSONEncoder().encode(templates)
        guard data.count <= Self.maximumFileBytes else { throw TerminalSecretOperationError.invalidTemplate }
        Self.lock.lock(); defer { Self.lock.unlock() }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try TerminalToolPrivateWriter.write(data, to: file)
    }
}

@MainActor
final class TerminalSecretUseCoordinator {
    struct Target: Equatable {
        let tabID: UUID
        let generation: UUID
        let controlEpoch: UUID
        let tabTitle: String
    }

    typealias ReadSecret = (UUID, Int) async throws -> Data
    typealias Approve = (TerminalSecretUseApproval) async -> Bool
    typealias Execute = (TerminalRuntimeProtectedRequest,
                         TerminalRuntimeExecutionIdentity) async throws -> TerminalRuntimeProtectedResult
    typealias ResolvePrincipal = () -> MCPPrincipal?
    typealias ResolveTarget = () -> Target?
    typealias ResolveTemplate = () -> TerminalSecretOperationTemplate?
    typealias Audit = ([String: String]) -> Void

    private let readSecret: ReadSecret
    private let approve: Approve
    private let execute: Execute
    private let now: () -> Date
    private let audit: Audit

    init(readSecret: @escaping (UUID, Int) async throws -> Data,
         approve: @escaping (TerminalSecretUseApproval) async -> Bool,
         execute: @escaping (TerminalRuntimeProtectedRequest, TerminalRuntimeExecutionIdentity) async throws -> TerminalRuntimeProtectedResult,
         now: @escaping () -> Date = Date.init,
         audit: @escaping ([String: String]) -> Void = { _ in }) {
        self.readSecret = readSecret; self.approve = approve; self.execute = execute
        self.now = now; self.audit = audit
    }

    func run(template: TerminalSecretOperationTemplate,
             parameters: [String: TerminalSecretOperationValue],
             bindings: [String: UUID],
             identity: TerminalRuntimeExecutionIdentity,
             target: Target,
             currentPrincipal: ResolvePrincipal,
             currentTarget: ResolveTarget,
             currentTemplate: ResolveTemplate) async -> Result<TerminalSecretUseOutcome, TerminalSecretOperationError> {
        let operationID = UUID()
        do {
            try template.validate(parameters: parameters, bindings: bindings)
            guard permits(identity, principal: currentPrincipal()) else {
                throw TerminalSecretOperationError.denied
            }
            let fingerprint = try Self.fingerprint(operationID: operationID, template: template,
                                                   parameters: parameters, bindings: bindings,
                                                   target: target, identity: identity)
            let approval = TerminalSecretUseApproval(operationID: operationID, templateName: template.name,
                targetSummary: template.targetSummary, tabTitle: target.tabTitle)
            guard await approve(approval) else { throw TerminalSecretOperationError.denied }
            try recheck(identity, template: template, target: target,
                        currentPrincipal: currentPrincipal, currentTarget: currentTarget,
                        currentTemplate: currentTemplate, fingerprint: fingerprint,
                        operationID: operationID, parameters: parameters, bindings: bindings)
            var secrets: [String: Data] = [:]
            for slot in template.bindingSlots {
                guard let reference = bindings[slot.name] else { throw TerminalSecretOperationError.invalidBinding }
                let value = try await readSecret(reference, slot.maxBytes)
                guard !value.isEmpty, value.count <= slot.maxBytes,
                      String(data: value, encoding: .utf8) != nil else {
                    throw TerminalSecretOperationError.invalidBinding
                }
                secrets[slot.name] = value
            }
            try recheck(identity, template: template, target: target,
                        currentPrincipal: currentPrincipal, currentTarget: currentTarget,
                        currentTemplate: currentTemplate, fingerprint: fingerprint,
                        operationID: operationID, parameters: parameters, bindings: bindings)
            let payload = try Self.payload(parameters: parameters, secrets: secrets)
            let request = TerminalRuntimeProtectedRequest(operationID: operationID,
                executable: template.executable, arguments: template.arguments, directory: template.directory,
                stdinData: payload, timeoutSeconds: template.timeoutSeconds,
                projectedFields: template.projectedFields)
            let result = try await execute(request, identity)
            let outcome = TerminalSecretUseOutcome(operationID: operationID,
                status: result.status.rawValue, fields: projected(result.fields, allowed: template.projectedFields))
            audit(["operation": operationID.uuidString, "template": template.id.uuidString,
                   "templateVersion": String(template.version), "tab": target.tabID.uuidString,
                   "generation": target.generation.uuidString, "status": outcome.status,
                   "bindings": bindings.values.map(\.uuidString).sorted().joined(separator: ",")])
            return .success(outcome)
        } catch let error as TerminalSecretOperationError {
            audit(["operation": operationID.uuidString, "template": template.id.uuidString,
                   "status": error.rawValue])
            return .failure(error)
        } catch {
            audit(["operation": operationID.uuidString, "template": template.id.uuidString,
                   "status": TerminalSecretOperationError.executionFailed.rawValue])
            return .failure(.executionFailed)
        }
    }

    private func permits(_ identity: TerminalRuntimeExecutionIdentity,
                         principal: MCPPrincipal?) -> Bool {
        guard let principal, case .token(let record) = principal,
              record.id == identity.tokenID,
              record.policyVersion == identity.policyVersion,
              record.isActive(now: now()),
              principal.allows(tool: .secretUse) else { return false }
        return true
    }

    private func recheck(_ identity: TerminalRuntimeExecutionIdentity,
                         template: TerminalSecretOperationTemplate, target: Target,
                         currentPrincipal: ResolvePrincipal, currentTarget: ResolveTarget,
                         currentTemplate: ResolveTemplate, fingerprint: String,
                         operationID: UUID, parameters: [String: TerminalSecretOperationValue],
                         bindings: [String: UUID]) throws {
        guard permits(identity, principal: currentPrincipal()) else {
            throw TerminalSecretOperationError.denied
        }
        guard let latest = currentTarget(), latest == target else {
            throw TerminalSecretOperationError.stale
        }
        guard let latest = currentTemplate(), latest == template else {
            throw TerminalSecretOperationError.stale
        }
        guard let recomputed = try? Self.fingerprint(operationID: operationID, template: latest,
                parameters: parameters, bindings: bindings, target: target, identity: identity),
              recomputed == fingerprint else { throw TerminalSecretOperationError.stale }
    }

    private func projected(_ fields: [String: TerminalRuntimeProtectedValue]?,
                           allowed: [String]?) -> [String: TerminalRuntimeProtectedValue]? {
        guard let fields, let allowed else { return nil }
        let allowedKeys = Set(allowed)
        return fields.filter { allowedKeys.contains($0.key) }
    }

    private func bindingsTab(_ identity: TerminalRuntimeExecutionIdentity) -> UUID? { nil }

    static func fingerprint(operationID: UUID, template: TerminalSecretOperationTemplate,
                            parameters: [String: TerminalSecretOperationValue],
                            bindings: [String: UUID], target: Target,
                            identity: TerminalRuntimeExecutionIdentity) throws -> String {
        let parameterJSON = parameters.mapValues(\.jsonObject)
        let canonical: [String: Any] = [
            "operation": operationID.uuidString,
            "tab": target.tabID.uuidString,
            "generation": target.generation.uuidString,
            "controlEpoch": target.controlEpoch.uuidString,
            "template": template.id.uuidString,
            "templateVersion": String(template.version),
            "token": identity.tokenID.uuidString,
            "policyVersion": String(identity.policyVersion),
            "parameters": parameterJSON,
            "bindings": bindings.mapValues(\.uuidString)
        ]
        let data = try JSONSerialization.data(withJSONObject: canonical, options: [.sortedKeys])
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func payload(parameters: [String: TerminalSecretOperationValue],
                        secrets: [String: Data]) throws -> Data {
        let payload: [String: Any] = [
            "parameters": parameters.mapValues(\.jsonObject),
            "bindings": secrets.mapValues { String(decoding: $0, as: UTF8.self) }
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }
}

nonisolated struct TerminalSecretCaptureRequest: Codable, Equatable, Sendable {
    let tabID: UUID?
    let generation: UUID?
    let context: String
    let namespace: String
    let resourceName: String
    let dataKey: String
    let destinationName: String

    func validate() throws {
        func identifier(_ value: String, _ limit: Int) -> Bool {
            !value.isEmpty && value.utf8.count <= limit && !value.contains("\0")
                && !value.contains(where: { $0.isWhitespace || $0 == ";" || $0 == "|" || $0 == "\n" })
        }
        let display = destinationName
        guard identifier(context, 128), identifier(namespace, 63), identifier(resourceName, 253),
              identifier(dataKey, 253),
              !display.isEmpty, display.utf8.count <= 80,
              !display.contains("\0"), !display.contains(where: { $0.isNewline }),
              !TerminalSecretBoundary.containsCredential(display) else {
            throw TerminalSecretOperationError.invalidParameters
        }
    }
}

/// Capture must run through the logged-in tab's own Kubernetes identity. The
/// current runtime spawns a fresh minimal environment, so it cannot prove that
/// binding; fail closed rather than shelling out or reading a local kubeconfig.
@MainActor
final class TerminalSecretCaptureCoordinator {
    func run(_ request: TerminalSecretCaptureRequest, identity: TerminalRuntimeExecutionIdentity,
             principal: MCPPrincipal?, target: TerminalSecretUseCoordinator.Target?) -> Result<String, TerminalSecretOperationError> {
        do { try request.validate() }
        catch { return .failure(.invalidParameters) }
        guard let principal, case .token(let record) = principal,
              record.id == identity.tokenID, record.policyVersion == identity.policyVersion,
              record.isActive(now: Date()), principal.allows(tool: .secretCapture) else {
            return .failure(.denied)
        }
        guard let target, request.tabID == target.tabID,
              request.generation == target.generation else {
            return .failure(.stale)
        }
        return .failure(.protectedChannelUnavailable)
    }
}
