import XCTest
@testable import museterm

final class TerminalAgentImageUploadTrackerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func pair(baseline: String = "> ") -> TerminalAgentImageUploadTracker {
        var tracker = TerminalAgentImageUploadTracker()
        tracker.beginUpload(id: "A", kind: .agy, baselineScreen: baseline, now: start)
        tracker.beginUpload(id: "B", kind: .agy, baselineScreen: baseline, now: start.addingTimeInterval(1))
        return tracker
    }

    func testAttachmentStatusRowsCountOneImage() {
        let statuses = [
            "📎 1 Media(s) attached", "📎 1 media attached (a.png, PNG)  (1 KB)",
            "📎 1 image(s) attached (1 KB)", "📎 1 media attached  (1 KB)",
            "📎 screenshot.png", "🖼️ foo.png", "🖼 foo.png", "📷 image.jpg",
            "uploaded_media_123_abc.png", "uploaded_media_1740000000_1", "[draft.heic]",
            "[Attachment #1]", "[Pasted Image #1]", "Image #1", "[图片 #1]",
            "1 张图片", "1 attachment", "已附加 1 张图片", "1 image attached",
        ]
        for status in statuses {
            var tracker = pair()
            let result = tracker.evaluate(screen: status + "\n> ", now: start.addingTimeInterval(2))
            XCTAssertEqual(result.completedIDs, ["A"], status)
            XCTAssertEqual(tracker.pending.map(\.id), ["B"], status)
        }
    }

    func testAGYDisclosureOnlyCreditsNewAttachments() {
        let now = start.addingTimeInterval(2)
        var tracker = pair(baseline: "▸ 📎 2 media attached  (ctrl+o to expand)")
        XCTAssertTrue(tracker.evaluate(screen: "▾ 📎 2 media attached  (ctrl+o to collapse)", now: now).isEmpty)
        let next = "▸ 📎 3 media attached  (ctrl+o to expand)"
        XCTAssertEqual(tracker.evaluate(screen: next, now: now).completedIDs, ["A"])
        XCTAssertTrue(tracker.evaluate(screen: next, now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "▸ 📎 4 media attached", now: now).completedIDs, ["B"])
    }

    func testInlinePromptAndWrappedRows() {
        let screens = [
            "│ ❯ Summarize [Image #1] please │", "> uploaded_media_123_abc.png describe",
            "› 我想问一下 📎 1 media attached (a.png, PNG)  (1 KB)",
            "│ ❯ [Pasted Ima│\n│ge #1] │", "📎 1 media att\nached  (13 KB)",
            "📎 [Image #1] 1 image attached",
            "│ ▸ 📎 1 media att│\n│ached  (ctrl+o to expand) │",
        ]
        for screen in screens {
            var tracker = pair()
            let result = tracker.evaluate(screen: screen, now: start.addingTimeInterval(2))
            XCTAssertEqual(result.completedIDs, ["A"], screen)
        }
    }

    func testChatAndProgressAreNotCompletionSignals() {
        let screens = [
            "Uploading 2 images...", "Uploading 2 attachments…", "正在上传 2 张图片",
            "I found 2 images in the folder.", "There are 2 media attached to that message.",
            "目录里有 2 张图片。", "Try [image processing] next", "[image processing]",
            "I can see [Image #1] in your example.", "Image #1 is a screenshot.",
            "See uploaded_media_123_abc.png for details.", "This says Upload failed",
            "> upload 2 images", "📎 uploading 2 images...", "Reading [Attachment #2] now",
            "▸ 2 images", "▸ See 📎 2 media attached", "▸ 📎 2 media attached to that message.",
            "▸ Read [Image #1] for context",
        ]
        for screen in screens {
            var tracker = pair()
            let result = tracker.evaluate(screen: screen, now: start.addingTimeInterval(2))
            XCTAssertTrue(result.isEmpty, screen)
        }
    }

    func testChipAndCounterAreOneCreditInEitherOrderAcrossFrames() {
        for frames in [
            ["[Image #1]", "[Image #1]\n1 image attached", "📎 1 media attached"],
            ["1 attachment", "[Image #1]", "[Image #1]\n1 attachment"],
            ["[Image #1]\n1 image attached", "1 image attached", "[图片 #1]"],
        ] {
            var tracker = pair()
            let now = start.addingTimeInterval(2)
            XCTAssertEqual(tracker.evaluate(screen: frames[0], now: now).completedIDs, ["A"])
            for frame in frames.dropFirst() {
                XCTAssertTrue(tracker.evaluate(screen: frame, now: now).isEmpty, frame)
            }
            XCTAssertEqual(tracker.evaluate(screen: "📎 2 Media(s) attached", now: now).completedIDs, ["B"])
        }
    }

    func testDistinctGeneratedNamesCanReplaceOneAnotherOnTheSameRow() {
        var tracker = pair()
        let now = start.addingTimeInterval(2)
        XCTAssertEqual(tracker.evaluate(screen: "uploaded_media_100_1", now: now).completedIDs, ["A"])
        XCTAssertTrue(tracker.evaluate(screen: "📎 uploaded_media_100_1.png", now: now).isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "1 media attached", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "uploaded_media_100_2.png", now: now).completedIDs, ["B"])
    }

    func testOneAttachmentWithSeveralLabelsIsOnlyCreditedOnce() {
        let now = start.addingTimeInterval(2)
        for frame in [
            "[Image #1]\nuploaded_media_123_abc.png\n1 image attached",
            "❯ [Image #1] [shot.png] 📎 uploaded_media_123_abc.png",
            "📎 shot.png\n[shot.png]",
            "[Image]\n[图片]\n[Attachment]",
            "uploaded_media_123_abc.png\n[uploaded_media_123_abc.png]",
        ] {
            var tracker = pair()
            XCTAssertEqual(tracker.evaluate(screen: frame, now: now).completedIDs, ["A"], frame)
            XCTAssertTrue(tracker.evaluate(screen: frame + "\n1 media attached", now: now).isEmpty, frame)
            XCTAssertEqual(tracker.evaluate(screen: "2 images attached", now: now).completedIDs, ["B"], frame)
        }
    }

    func testMultipleDistinctAttachmentsOfSameFormCompleteInOrder() {
        for frame in [
            "[first.png] [second.jpg]", "📎 first.png 📎 second.jpg", "[Image] [Image]",
            "uploaded_media_123_1.png\nuploaded_media_123_2.png",
            "[Image #7] [Image #8]\nuploaded_media_123_1.png\n2 images attached",
        ] {
            var tracker = pair()
            let result = tracker.evaluate(screen: frame, now: start.addingTimeInterval(2))
            XCTAssertEqual(result.completedIDs, ["A", "B"], frame)
        }
    }

    func testBlankRedrawBetweenProgressAndErrorPreservesOwner() {
        var tracker = pair()
        let now = start.addingTimeInterval(2)
        XCTAssertTrue(tracker.evaluate(screen: "Uploading image...", now: now).isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "", now: now).isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "   \n\t", now: now).isEmpty)
        let failed = tracker.evaluate(screen: "Upload failed", now: now)
        XCTAssertEqual(failed.failedIDs, ["A"])
        XCTAssertTrue(failed.completedIDs.isEmpty)
        XCTAssertEqual(tracker.pending.map(\.id), ["B"])
    }

    func testBlankScreenStillExpiresPendingUploadsIndividually() {
        var tracker = pair()
        let expiry = start.addingTimeInterval(TerminalAgentImageUploadTracker.defaultTimeout)
        XCTAssertTrue(tracker.evaluate(screen: "Uploading…", now: start.addingTimeInterval(2)).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "", now: expiry).timedOutIDs, ["A"])
        XCTAssertEqual(tracker.pending.map(\.id), ["B"])
        XCTAssertEqual(tracker.evaluate(screen: "", now: expiry.addingTimeInterval(1)).timedOutIDs, ["B"])
        XCTAssertNil(tracker.activeKind)
    }

    func testErrorPrefixInOrdinaryTextIsNotAnUploadFailure() {
        let now = start.addingTimeInterval(2)
        for frame in ["Upload failed when I tried this yesterday.", "Failed to upload image examples", "上传失败时应该怎么处理？"] {
            var tracker = pair()
            XCTAssertTrue(tracker.evaluate(screen: frame, now: now).isEmpty, frame)
        }
        for frame in ["Upload failed: network timeout", "⚠️ Failed to upload image", "Error uploading media.", "图片上传失败：超时"] {
            var tracker = pair()
            XCTAssertEqual(tracker.evaluate(screen: frame, now: now).failedIDs, ["A"], frame)
        }
    }

    func testSingleFirstVisibleIndexThenNextIndexAreSequential() {
        var tracker = pair()
        let now = start.addingTimeInterval(2)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #7]", now: now).completedIDs, ["A"])
        XCTAssertTrue(tracker.evaluate(screen: "[Image #7] 1 image attached", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #8]", now: now).completedIDs, ["B"])
    }

    func testKnownBaselineSupportsSkippedIndexAndMultipleVisibleChips() {
        var tracker = pair(baseline: "[Image #5]")
        let now = start.addingTimeInterval(2)
        XCTAssertTrue(tracker.evaluate(screen: "Image #5", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #7]", now: now).completedIDs, ["A", "B"])
        tracker = pair()
        XCTAssertEqual(tracker.evaluate(screen: "> [Image #7] [Image #8]", now: now).completedIDs, ["A", "B"])
    }

    func testRedrawingBaselineInAnotherFormatDoesNotCreditItAgain() {
        let now = start.addingTimeInterval(2)
        var tracker = pair(baseline: "[Image #1]")
        XCTAssertTrue(tracker.evaluate(screen: "1 image attached", now: now).isEmpty)
        tracker = pair(baseline: "1 image attached")
        XCTAssertTrue(tracker.evaluate(screen: "[Image #1]", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #1] [Image #2]", now: now).completedIDs, ["A"])
    }

    func testFailedUploadConsumesItsOwnProgressCueOnly() {
        var tracker = pair()
        let now = start.addingTimeInterval(2)
        XCTAssertTrue(tracker.evaluate(screen: "Uploading image...", now: now).isEmpty)
        let failed = tracker.evaluate(screen: "Upload failed", now: now)
        XCTAssertEqual(failed.failedIDs, ["A"])
        XCTAssertTrue(failed.completedIDs.isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "Upload failed", now: now).isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "Uploading image...", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "Upload failed", now: now).failedIDs, ["B"])
    }

    func testProgressDisappearingAfterChipDoesNotCompleteNextImage() {
        var tracker = pair()
        let now = start.addingTimeInterval(2)
        XCTAssertTrue(tracker.evaluate(screen: "Uploading…", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #1]\nUploading…", now: now).completedIDs, ["A"])
        XCTAssertTrue(tracker.evaluate(screen: "[Image #1]", now: now).isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "Uploading…", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "Ready", now: now).completedIDs, ["B"])
    }

    func testExistingProgressAndErrorDoNotApplyToNewPaste() {
        var tracker = pair(baseline: "Uploading…\n上传失败")
        let now = start.addingTimeInterval(2)
        XCTAssertTrue(tracker.evaluate(screen: "上传失败", now: now).isEmpty)
        XCTAssertTrue(tracker.evaluate(screen: "Ready", now: now).isEmpty)
        XCTAssertEqual(tracker.evaluate(screen: "上传失败", now: now).failedIDs, ["A"])
        XCTAssertEqual(tracker.evaluate(screen: "📎 1 Media(s) attached", now: now).completedIDs, ["B"])
    }

    func testTimeoutDoesNotTransferOldCueAndNextBatchStartsFresh() {
        var tracker = pair()
        XCTAssertTrue(tracker.evaluate(screen: "Uploading…", now: start.addingTimeInterval(2)).isEmpty)
        let expiry = start.addingTimeInterval(TerminalAgentImageUploadTracker.defaultTimeout)
        XCTAssertEqual(tracker.nextExpirationDate, expiry)
        let first = tracker.evaluate(screen: "Ready", now: expiry)
        XCTAssertEqual(first.timedOutIDs, ["A"])
        XCTAssertTrue(first.completedIDs.isEmpty)
        let next = expiry.addingTimeInterval(1)
        XCTAssertEqual(tracker.nextExpirationDate, next)
        XCTAssertEqual(tracker.evaluate(screen: "Ready", now: next).timedOutIDs, ["B"])
        XCTAssertNil(tracker.activeKind)
        XCTAssertNil(tracker.nextExpirationDate)
        tracker.beginUpload(id: "C", kind: .agy, baselineScreen: ">", now: next)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #7]", now: next).completedIDs, ["C"])
    }

    func testClearingPartialBatchDiscardsPriorCredit() {
        var tracker = pair()
        let now = start.addingTimeInterval(2)
        XCTAssertEqual(tracker.evaluate(screen: "[Image #1]", now: now).completedIDs, ["A"])
        XCTAssertEqual(tracker.clearAll(), ["B"])
        XCTAssertTrue(tracker.evaluate(screen: "[Image #2]", now: now).isEmpty)
        tracker.beginUpload(id: "C", kind: .agy, baselineScreen: ">", now: now)
        XCTAssertEqual(tracker.evaluate(screen: "1 attachment", now: now).completedIDs, ["C"])
    }
}
