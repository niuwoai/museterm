import Foundation
import XCTest
@testable import museterm

final class TabShortIDTests: XCTestCase {
    func testEncodingIsDeterministicFourCharsAndExcludesConfusableLetters() {
        let forbidden: Set<Character> = ["i", "l", "o", "I", "L", "O"]
        let allowed = Set(TabShortID.alphabet)
        XCTAssertEqual(allowed.count, 33)
        XCTAssertTrue(allowed.isDisjoint(with: forbidden))

        for _ in 0..<2000 {
            let uuid = UUID()
            let first = TabShortID.encode(uuid)
            let second = TabShortID.encode(uuid)
            XCTAssertEqual(first, second, "Encoding must be deterministic for the same UUID")
            XCTAssertEqual(first.count, 4)
            for ch in first {
                XCTAssertTrue(allowed.contains(ch), "Unexpected char '\(ch)' in shortID \(first)")
                XCTAssertFalse(forbidden.contains(ch), "Confusable char '\(ch)' must never appear in shortID")
            }
        }
    }

    func testNormalizationIsCaseInsensitiveSupportsHashPrefixAndRejectsInvalidInput() {
        let uuid = UUID()
        let code = TabShortID.encode(uuid)

        XCTAssertEqual(TabShortID.normalizedCandidate(code), code)
        XCTAssertEqual(TabShortID.normalizedCandidate(code.uppercased()), code)
        XCTAssertEqual(TabShortID.normalizedCandidate("  #\(code.uppercased())  "), code)

        XCTAssertNil(TabShortID.normalizedCandidate("1"))
        XCTAssertNil(TabShortID.normalizedCandidate("selected"))
        XCTAssertNil(TabShortID.normalizedCandidate("abcd1"))
        XCTAssertNil(TabShortID.normalizedCandidate("abc"))
        XCTAssertNil(TabShortID.normalizedCandidate("ab1l")) // contains 'l'
        XCTAssertNil(TabShortID.normalizedCandidate("ab0o")) // contains 'o'
        XCTAssertNil(TabShortID.normalizedCandidate("ab1i")) // contains 'i'
        XCTAssertNil(TabShortID.normalizedCandidate("tab-")) // contains '-'

        XCTAssertTrue(TabShortID.matchesExplicitIdentifier(uuid.uuidString, tabID: uuid))
        XCTAssertTrue(TabShortID.matchesExplicitIdentifier(code, tabID: uuid))
        XCTAssertTrue(TabShortID.matchesExplicitIdentifier(code.uppercased(), tabID: uuid))
        XCTAssertTrue(TabShortID.matchesExplicitIdentifier("#\(code)", tabID: uuid))
        XCTAssertFalse(TabShortID.matchesExplicitIdentifier("1", tabID: uuid))
        XCTAssertFalse(TabShortID.matchesExplicitIdentifier("selected", tabID: uuid))
        XCTAssertFalse(TabShortID.matchesExplicitIdentifier(UUID().uuidString, tabID: uuid))
    }

    @MainActor
    func testToolTabResolvesByShortIDAndSurvivesMiddleTabClosure() throws {
        let workspace = TerminalWorkspace()
        let tabA = workspace.newTab()
        let tabB = workspace.newTab()
        let tabC = workspace.newTab()

        let shortC = tabC.shortID
        XCTAssertEqual(tabC.sidebarRow.shortID, shortC)

        // Lookup by lowercase, uppercase, and #-prefixed shortID all resolve to tabC.
        XCTAssertEqual(try workspace.toolTab(matching: shortC).id, tabC.id)
        XCTAssertEqual(try workspace.toolTab(matching: shortC.uppercased()).id, tabC.id)
        XCTAssertEqual(try workspace.toolTab(matching: "#\(shortC)").id, tabC.id)

        // Close middle tab B so positional index of C shifts (index 3 -> index 2).
        workspace.close(tabB)

        // Tab C's shortID is completely unchanged and still resolves directly to tabC.
        XCTAssertEqual(tabC.shortID, shortC)
        XCTAssertEqual(try workspace.toolTab(matching: shortC).id, tabC.id)
        XCTAssertEqual(try workspace.toolTab(matching: tabA.shortID).id, tabA.id)
    }

    @MainActor
    func testToolSnapshotCarriesShortID() throws {
        let workspace = TerminalWorkspace()
        let tab = workspace.newTab()
        let snapshots = workspace.toolSnapshots(maxHistoryCharacters: 0)
        let match = try XCTUnwrap(snapshots.first(where: { $0.id == tab.id.uuidString }))
        XCTAssertEqual(match.shortID, tab.shortID)
    }
}
