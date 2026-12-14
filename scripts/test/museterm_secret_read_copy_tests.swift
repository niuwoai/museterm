import AppKit
import LocalAuthentication
import XCTest

// Compiled with the actual vault/settings sources. No Keychain reads or Touch
// ID interactions; all clipboard assertions use isolated named pasteboards.
final class SecretReadCopyRegression: XCTestCase {
    func testReadSessionEntryAndAbsoluteDeadline() {
        MainActor.assumeIsolated {
            let entry = UUID()
            let now = ContinuousClock.now
            let context = LAContext()
            defer { context.invalidate() }
            let deadline = now + .seconds(60)
            let session = MuseTermSecretReadSession(context: context, entryID: entry, deadline: deadline)
            XCTAssertTrue(session.context === context)
            XCTAssertTrue(session.allows(entry, at: now))
            XCTAssertTrue(session.allows(entry, at: now + .seconds(59)))
            XCTAssertFalse(session.allows(entry, at: deadline))
            XCTAssertFalse(session.allows(entry, at: now + .seconds(61)))
            XCTAssertFalse(session.allows(UUID(), at: now))
            // Mutation and automated generation have no UI read scope.
            XCTAssertFalse(session.allows(nil, at: now))
            XCTAssertEqual(session.deadline, deadline)
        }
    }

    func testSelectedCopyAndExpiry() {
        MainActor.assumeIsolated {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let view = MuseTermSecretTextView()
            view.string = "before 😀 fixture after"
            let chosen = "😀 fixture"
            view.setSelectedRange((view.string as NSString).range(of: chosen))
            view.copySelection = { try MuseTermSecretClipboard.copy($0, to: board, lifetime: .milliseconds(30)) }
            view.copy(nil)
            XCTAssertEqual(board.string(forType: .string), chosen)
            XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
            XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.TransientType")) == true)
            let export = NSPasteboard.withUniqueName()
            defer { export.releaseGlobally() }
            XCTAssertFalse(view.writeSelection(to: export, types: [.string]))
            XCTAssertNil(export.string(forType: .string))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertNil(board.string(forType: .string))
        }
    }

    func testClipboardExpiryPreservesSubsequentUserContent() throws {
        try MainActor.assumeIsolated {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try MuseTermSecretClipboard.copy("fixture", to: board, lifetime: .milliseconds(30))
            board.clearContents()
            board.setString("later-user-content", forType: .string)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(board.string(forType: .string), "later-user-content")
        }
    }
}

@main
struct SecretReadCopyTests {
    static func main() {
        let suite = SecretReadCopyRegression.defaultTestSuite
        suite.run()
        guard let result = suite.testRun, result.executionCount == 3 else { exit(2) }
        exit(result.totalFailureCount == 0 ? 0 : 1)
    }
}
