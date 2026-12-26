import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let openSkillGuideSheet = Notification.Name("MuseTermOpenSkillGuideSheet")
}

/// Interactive preview, copy, and export sheet for MuseTerm's canonical AI Skill & Usage Guide (`SKILL.md`).
struct MuseTermSkillGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTopic = "all"
    @State private var statusMessage = ""

    private var renderedMarkdown: String {
        MuseTermSkillGuide.renderSkillMarkdown(
            topic: selectedTopic == "all" ? nil : selectedTopic,
            mode: .full
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string("skill_guide.title"))
                        .font(.title2.weight(.semibold))
                    Text(L10n.string("skill_guide.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.string("action.done")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    topicChip(id: "all", label: L10n.string("skill_guide.topic.all"))
                    ForEach(MuseTermSkillGuide.topics) { section in
                        topicChip(id: section.id, label: section.id)
                    }
                }
                .padding(.vertical, 2)
            }

            ScrollView {
                Text(renderedMarkdown)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            }

            HStack(spacing: 10) {
                Button {
                    copyFullSkill()
                } label: {
                    Label(L10n.string("skill_guide.copy_full"), systemImage: "doc.on.doc")
                }

                if selectedTopic != "all" {
                    Button {
                        copyCurrentSelection()
                    } label: {
                        Label(L10n.string("skill_guide.copy_section"), systemImage: "doc.on.clipboard")
                    }
                }

                Button {
                    exportSkillMarkdown()
                } label: {
                    Label(L10n.string("skill_guide.export"), systemImage: "square.and.arrow.down")
                }

                Spacer()

                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 780, minHeight: 540, idealHeight: 620)
    }

    private func topicChip(id: String, label: String) -> some View {
        let isSelected = selectedTopic == id
        return Button {
            selectedTopic = id
        } label: {
            Text(label)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func copyFullSkill() {
        let text = MuseTermSkillGuide.renderSkillMarkdown(topic: nil, mode: .full)
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.setString(text, forType: .string)
        statusMessage = ok ? L10n.string("skill_guide.copied") : L10n.string("skill_guide.copy_failed")
    }

    private func copyCurrentSelection() {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.setString(renderedMarkdown, forType: .string)
        statusMessage = ok ? L10n.string("skill_guide.copied") : L10n.string("skill_guide.copy_failed")
    }

    private func exportSkillMarkdown() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SKILL.md"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = MuseTermSkillGuide.renderSkillMarkdown(topic: nil, mode: .full)
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            statusMessage = L10n.format("skill_guide.exported", url.lastPathComponent)
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
