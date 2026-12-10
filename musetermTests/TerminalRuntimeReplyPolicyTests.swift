import Foundation
import XCTest
@testable import museterm

final class TerminalRuntimeReplyPolicyTests: XCTestCase {
    func testKittyRepliesAllowImageNumberPlacementFrameAndKnownErrors() {
        let replies = [
            "i=771;OK",
            "i=772,p=19;OK",
            "i=773,I=2,p=20,r=3;OK",
            "I=7;EINVAL: bad payload",
            "i=773,I=2,p=20;EINVAL: image ID and number are mutually exclusive",
            "i=773,p=20;ENOENT: image not found",
            "i=774;EINVAL: unsupported medium",
            "i=775;ENOTSUP",
            "i=775;ENOTSUP: unsupported transmission"
        ]
        for reply in replies {
            XCTAssertTrue(TerminalRuntimeReplyPolicy.allows(Data(Self.kitty(reply).utf8)), reply)
        }
        let mixed = "\u{1b}[0n" + Self.kitty(replies[1]) + "\u{1b}]10;rgb:ffff/0000/abcd\u{7}"
        XCTAssertTrue(TerminalRuntimeReplyPolicy.allows(Data(mixed.utf8)))
    }

    func testKittyReplyDoesNotAllowImageCommandsOrUntrustedPayloads() {
        let payloads = [
            "a=T,i=772;AAAA",
            "p=19;OK",
            "i=772,i=773;OK",
            "i=772,p=19,z=1;OK",
            "i=772,p=19,r=1;ENOENT: image not found",
            "i=12345678901;OK",
            "i=772;ENOENT: arbitrary text",
            "i=772;EOTHER: image not found",
            "i=772;OK\r\n",
            "i=772;OK\u{7}",
            "i=772;OK\u{1b}[5n"
        ]
        for payload in payloads {
            XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data(Self.kitty(payload).utf8)), payload.debugDescription)
        }
        let valid = Self.kitty("i=772,p=19;OK")
        for frame in [String(valid.dropLast()), valid + "\n", "text" + valid, valid + "text", valid + "\u{1b}]52;c;private\u{7}"] {
            XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data(frame.utf8)), frame.debugDescription)
        }
    }

    func testKittyRepliesAcceptPairedSevenAndEightBitFraming() {
        let body = Array("Gi=772,p=19;OK".utf8)
        XCTAssertTrue(TerminalRuntimeReplyPolicy.allows(Data([0x9f] + body + [0x9c])))
        XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data([0x9f] + body + [0x1b, 0x5c])))
        XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data([0x1b, 0x5f] + body + [0x9c])))
        XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data("\u{009f}Gi=772,p=19;OK\u{009c}".utf8)))
    }

    func testKittyRepliesPreserveBatchAndByteLimits() {
        let short = Self.kitty("i=1;OK")
        XCTAssertTrue(TerminalRuntimeReplyPolicy.allows(Data(String(repeating: short, count: 16).utf8)))
        XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data(String(repeating: short, count: 17).utf8)))
        let long = Self.kitty("i=4294967295,I=4294967295,p=4294967295;EINVAL: source and destination rectangles overlap")
        XCTAssertFalse(TerminalRuntimeReplyPolicy.allows(Data(String(repeating: long, count: 16).utf8)))
    }

    private static func kitty(_ body: String) -> String { "\u{1b}_G\(body)\u{1b}\\" }
}
