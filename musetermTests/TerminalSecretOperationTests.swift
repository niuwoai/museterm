import Foundation
import XCTest
@testable import museterm

@MainActor
final class TerminalSecretOperationTests: XCTestCase {
    private let tabID = UUID()
    private let generation = UUID()
    private let epoch = UUID()
    private let tokenID = UUID()
    private let secretID = UUID()

    private func template(projected: [String]? = nil) -> TerminalSecretOperationTemplate {
        TerminalSecretOperationTemplate(id: UUID(), name: "Synthetic query", executable: "/bin/cat",
            arguments: ["--fixture"], directory: "/private/tmp", timeoutSeconds: 5,
            parameters: [.init(name: "query", kind: .string, maxLength: 64)],
            bindingSlots: [.init(name: "db_credential", maxBytes: 128)],
            projectedFields: projected, version: 3)
    }

    private func principal(version: Int = 1) -> MCPPrincipal {
        .token(.init(id: tokenID, name: "Synthetic", digest: String(repeating: "0", count: 64),
            createdAt: Date(), expiresAt: Date().addingTimeInterval(3600), transports: [.stdio],
            permissions: [.secretUse, .secretCapture], recordings: .init(), executionContexts: .init(),
            policyVersion: version))
    }

    private func identity(policyVersion: Int = 1) -> TerminalRuntimeExecutionIdentity {
        .init(tokenID: tokenID, policyVersion: policyVersion, connectionID: UUID(), purpose: .secretUse)
    }

    private var target: TerminalSecretUseCoordinator.Target {
        .init(tabID: tabID, generation: generation, controlEpoch: epoch, tabTitle: "synthetic-tab")
    }

    private func coordinator(template: TerminalSecretOperationTemplate,
                             currentPrincipal: @escaping () -> MCPPrincipal?,
                             currentTarget: @escaping () -> TerminalSecretUseCoordinator.Target?,
                             currentTemplate: @escaping () -> TerminalSecretOperationTemplate?,
                             approve: @escaping (TerminalSecretUseApproval) async -> Bool = { _ in true },
                             execute: @escaping (TerminalRuntimeProtectedRequest,
                                                 TerminalRuntimeExecutionIdentity) async throws -> TerminalRuntimeProtectedResult
                                 = { _, _ in .init(status: .succeeded) },
                             audit: @escaping ([String: String]) -> Void = { _ in })
        -> (TerminalSecretUseCoordinator, () -> [String: String]) {
        var lastAudit: [String: String] = [:]
        let wrapped: ([String: String]) -> Void = { record in lastAudit = record; audit(record) }
        let coordinator = TerminalSecretUseCoordinator(
            readSecret: { id, maximum in
                XCTAssertEqual(id, self.secretID)
                let data = Data("synthetic-secret-value".utf8)
                XCTAssertLessThanOrEqual(data.count, maximum)
                return data
            }, approve: approve, execute: execute, audit: wrapped)
        return (coordinator, { lastAudit })
    }

    func testTemplateValidationRejectsUnsafeOrAmbiguousTemplates() {
        XCTAssertNoThrow(try template().validate())
        var relative = template()
        var broken = TerminalSecretOperationTemplate(id: relative.id, name: relative.name,
            executable: "cat", directory: relative.directory)
        XCTAssertThrowsError(try broken.validate())
        broken = relative; broken.bindingSlots = [.init(name: "Slot"), .init(name: "Slot")]
        XCTAssertThrowsError(try broken.validate())
        broken = relative; broken.parameters = [.init(name: "p", kind: .string), .init(name: "p", kind: .string)]
        XCTAssertThrowsError(try broken.validate())
        broken = relative; broken.timeoutSeconds = 31
        XCTAssertThrowsError(try broken.validate())
        relative.version = 0
        XCTAssertThrowsError(try relative.validate())
    }

    func testParametersAndBindingsMustMatchDeclaredTemplate() {
        let template = template()
        let good: [String: TerminalSecretOperationValue] = ["query": .string("select 1")]
        XCTAssertNoThrow(try template.validate(parameters: good, bindings: ["db_credential": secretID]))
        XCTAssertThrowsError(try template.validate(parameters: good, bindings: [:]))
        XCTAssertThrowsError(try template.validate(parameters: good, bindings: ["db_credential": secretID, "extra": UUID()]))
        XCTAssertThrowsError(try template.validate(parameters: [:], bindings: ["db_credential": secretID]))
        XCTAssertThrowsError(try template.validate(parameters: ["query": .integer(1)], bindings: ["db_credential": secretID]))
        XCTAssertThrowsError(try template.validate(parameters: ["query": .string(String(repeating: "a", count: 65))],
                                                   bindings: ["db_credential": secretID]))
    }

    func testApprovedRunKeepsSecretOutOfArgumentsResultAndAudit() async {
        let template = template(projected: ["status"])
        var executed: TerminalRuntimeProtectedRequest?
        let (coordinator, lastAudit) = coordinator(template: template,
            currentPrincipal: { self.principal() }, currentTarget: { self.target },
            currentTemplate: { template },
            execute: { request, _ in
                executed = request
                return .init(status: .succeeded, fields: [
                    "status": .string("ok"),
                    "leaked_field": .string("synthetic-secret-value")
                ])
            })
        let outcome = await coordinator.run(template: template,
            parameters: ["query": .string("select 1")], bindings: ["db_credential": secretID],
            identity: identity(), target: target,
            currentPrincipal: { self.principal() }, currentTarget: { self.target },
            currentTemplate: { template })
        guard case .success(let value) = outcome else { return XCTFail("Expected success: \(outcome)") }
        XCTAssertEqual(value.status, "succeeded")
        XCTAssertEqual(value.fields, ["status": .string("ok")], "Only declared fields may be projected")
        let request = try? XCTUnwrap(executed)
        XCTAssertEqual(request?.arguments, ["--fixture"], "Secret values must never become arguments")
        XCTAssertFalse(request?.arguments.joined().contains("synthetic-secret-value") ?? true)
        let stdin = String(decoding: request?.stdinData ?? Data(), as: UTF8.self)
        XCTAssertTrue(stdin.contains("synthetic-secret-value"), "Secret travels on the protected stdin channel")
        let audit = lastAudit()
        XCTAssertFalse(audit.values.joined(separator: " ").contains("synthetic-secret-value"))
        XCTAssertEqual(audit["status"], "succeeded")
    }

    func testDeniedApprovalNeverReadsOrExecutes() async {
        var executed = false
        let template = template()
        let (coordinator, _) = coordinator(template: template,
            currentPrincipal: { self.principal() }, currentTarget: { self.target },
            currentTemplate: { template }, approve: { _ in false },
            execute: { _, _ in executed = true; return .init(status: .succeeded) })
        let outcome = await coordinator.run(template: template,
            parameters: ["query": .string("select 1")], bindings: ["db_credential": secretID],
            identity: identity(), target: target,
            currentPrincipal: { self.principal() }, currentTarget: { self.target },
            currentTemplate: { template })
        XCTAssertEqual(outcome, .failure(.denied))
        XCTAssertFalse(executed)
    }

    struct ApprovalChanged: Error {}
    func testPolicyChangeAfterApprovalAbortsBeforeExecution() async {
        var current = principal()
        var executed = false
        let template = template()
        let (coordinator, _) = coordinator(template: template,
            currentPrincipal: { current }, currentTarget: { self.target }, currentTemplate: { template },
            approve: { _ in current = self.principal(version: 2); return true },
            execute: { _, _ in executed = true; return .init(status: .succeeded) })
        let outcome = await coordinator.run(template: template,
            parameters: ["query": .string("select 1")], bindings: ["db_credential": secretID],
            identity: identity(), target: target,
            currentPrincipal: { current }, currentTarget: { self.target }, currentTemplate: { template })
        XCTAssertEqual(outcome, .failure(.denied))
        XCTAssertFalse(executed, "A policy change during approval must stop the operation")
    }

    func testGenerationTemplateAndTargetChangesAbort() async {
        let template = template()
        for change in ["generation", "template", "tab"] {
            var currentTarget = target
            var currentTemplate: TerminalSecretOperationTemplate? = template
            var executed = false
            let (coordinator, _) = coordinator(template: template,
                currentPrincipal: { self.principal() }, currentTarget: { currentTarget },
                currentTemplate: { currentTemplate },
                approve: { _ in
                    if change == "generation" {
                        currentTarget = .init(tabID: self.tabID, generation: UUID(),
                                              controlEpoch: self.epoch, tabTitle: "synthetic-tab")
                    } else if change == "template" {
                        var moved = template; moved.version += 1; currentTemplate = moved
                    } else {
                        currentTarget = .init(tabID: UUID(), generation: self.generation,
                                              controlEpoch: self.epoch, tabTitle: "other")
                    }
                    return true
                },
                execute: { _, _ in executed = true; return .init(status: .succeeded) })
            let outcome = await coordinator.run(template: template,
                parameters: ["query": .string("select 1")], bindings: ["db_credential": secretID],
                identity: identity(), target: target,
                currentPrincipal: { self.principal() }, currentTarget: { currentTarget },
                currentTemplate: { currentTemplate })
            XCTAssertEqual(outcome, .failure(.stale), change)
            XCTAssertFalse(executed, change)
        }
    }

    func testRuntimeFailureMapsToFixedErrorWithoutValues() async {
        let template = template()
        let (coordinator, _) = coordinator(template: template,
            currentPrincipal: { self.principal() }, currentTarget: { self.target },
            currentTemplate: { template },
            execute: { _, _ in throw TerminalSecretOperationError.executionFailed })
        let outcome = await coordinator.run(template: template,
            parameters: ["query": .string("select 1")], bindings: ["db_credential": secretID],
            identity: identity(), target: target,
            currentPrincipal: { self.principal() }, currentTarget: { self.target },
            currentTemplate: { template })
        XCTAssertEqual(outcome, .failure(.executionFailed))
        XCTAssertFalse(String(describing: outcome).contains("synthetic-secret-value"))
    }

    func testKubernetesCaptureFailsClosedWithoutVaultWrite() {
        let capture = TerminalSecretCaptureRequest(tabID: tabID, generation: generation,
            context: "synthetic-context", namespace: "sso-beta", resourceName: "fixture-secret",
            dataKey: "data-key", destinationName: "Synthetic captured")
        let identity = TerminalRuntimeExecutionIdentity(tokenID: tokenID, policyVersion: 1,
            connectionID: UUID(), purpose: .secretCapture)
        let coordinator = TerminalSecretCaptureCoordinator()
        let outcome = coordinator.run(capture, identity: identity, principal: principal(), target: target)
        XCTAssertEqual(outcome, .failure(.protectedChannelUnavailable))
    }

    func testRegistryPersistsValidatedTemplatesPrivately() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = TerminalSecretOperationRegistry(directory: root)
        try registry.save([template()])
        XCTAssertEqual(try registry.templates().count, 1)
        let file = root.appendingPathComponent("secret-operation-templates.json")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        try TerminalToolPrivateWriter.write(Data("not json".utf8), to: file)
        XCTAssertThrowsError(try registry.templates())
    }
}
