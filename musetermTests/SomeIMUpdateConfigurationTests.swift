import AppKit
import Foundation
import Testing
@testable import museterm

struct SomeIMUpdateConfigurationTests {
    @Test
    func stableAppcastURLMatchesMuchtokenContract() {
        #expect(
            SomeIMUpdateConfiguration.feedURL?.absoluteString ==
                "https://some.im/api/v1/public/app-updates/appcast.xml?app_id=museterm&platform=macos&channel=stable"
        )
    }
}

struct UpdateReleaseNotesMarkdownTests {
    @Test
    func detectsMarkdownMarkers() {
        let hash = "#"
        let star = "*"
        let tick = "`"
        #expect(UpdateReleaseNotesMarkdown.looksLikeMarkdown(hash + hash + hash + " Fixed" + "\n\n- item"))
        #expect(UpdateReleaseNotesMarkdown.looksLikeMarkdown(star + star + "bold" + star + star + " intro"))
        #expect(UpdateReleaseNotesMarkdown.looksLikeMarkdown("run " + tick + "command" + tick + " now"))
        #expect(UpdateReleaseNotesMarkdown.looksLikeMarkdown("1. first\n2. second"))
    }

    @Test
    func plainTextIsNotTreatedAsMarkdown() {
        let plain = "MuseTerm 1.274.0 improves stability and performance."
        #expect(!UpdateReleaseNotesMarkdown.looksLikeMarkdown(plain))
    }

    @Test
    func rendersMarkdownWithoutRawMarkers() {
        let hash = "#"
        let star = "*"
        let tick = "`"
        let source = hash + hash + hash + " Fixed\n\n- Fixed crash\n- " + star + star + "Bold" + star + star + " and " + tick + "code" + tick
        let rendered = UpdateReleaseNotesMarkdown.render(source, fontSize: 13)
        #expect(rendered != nil)
        let string = rendered?.string ?? ""
        #expect(string.contains("Fixed crash"))
        #expect(string.contains("Bold"))
        #expect(string.contains("code"))
        #expect(!string.contains(hash + hash + hash))
        #expect(!string.contains(star + star))
        #expect(!string.contains(tick))
    }

    @Test
    func boldRunsBecomeBoldFont() {
        let star = "*"
        let source = star + star + "important" + star + star
        let rendered = UpdateReleaseNotesMarkdown.render(source, fontSize: 13)
        #expect(rendered != nil)
        var effective = NSRange()
        let attributes = rendered?.attributes(at: 0, effectiveRange: &effective) ?? [:]
        let font = attributes[.font] as? NSFont
        #expect(font != nil)
        #expect(NSFontManager.shared.traits(of: font!).contains(.boldFontMask))
    }

    @Test
    func inlineCodeRunsBecomeMonospacedFont() {
        let tick = "`"
        let source = tick + "cmd" + tick
        let rendered = UpdateReleaseNotesMarkdown.render(source, fontSize: 13)
        #expect(rendered != nil)
        var effective = NSRange()
        let attributes = rendered?.attributes(at: 0, effectiveRange: &effective) ?? [:]
        let font = attributes[.font] as? NSFont
        #expect(font != nil)
        #expect(font?.fontDescriptor.withDesign(.monospaced) != nil)
    }
}
