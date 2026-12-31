import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct OpsAnalysisPanel: View {
    let comparison: OpsComparison
    let preferences: TerminalPreferences?
    @ObservedObject var analysis: OpsAnalysis

    var body: some View {
        let request = OpsAnalysisRequest(comparison)
        VStack(alignment: .leading, spacing: 10) {
            if request.evidence.isEmpty {
                Label(L10n.string("ops.ai.none"), systemImage: "checkmark.circle")
                Spacer()
            } else {
                Text(L10n.format("ops.ai.disclosure", request.evidence.count, comparison.issues.count))
                    .font(.callout).foregroundStyle(.secondary)
                if let preferences {
                    OpsModelDestination(preferences: preferences)
                }
                ScrollView {
                    Text(verbatim: request.prompt).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxHeight: 128)
                HStack {
                    if analysis.running {
                        ProgressView().controlSize(.small)
                        Button(L10n.string("action.cancel")) { analysis.cancel() }
                    } else {
                        Button(L10n.string("ops.ai.send")) { analysis.start(request, preferences: preferences) }
                            .buttonStyle(.borderedProminent)
                    }
                    if let error = analysis.error { Text(error).foregroundStyle(.red).font(.caption) }
                }
                Text(L10n.string("ops.ai.note")).font(.caption).foregroundStyle(.secondary)
                List(request.evidence) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(item.id) · \(item.measure.title) · \(item.current?.label ?? "—")").bold()
                        if let advice = analysis.advice.first(where: { $0.id == item.id }) {
                            Text(verbatim: advice.hypothesis)
                            Text(verbatim: advice.check).foregroundStyle(.secondary)
                        } else {
                            Text(item.current?.check ?? "").foregroundStyle(.secondary)
                        }
                    }.textSelection(.enabled).padding(.vertical, 4)
                }
            }
        }
    }
}

private struct OpsModelDestination: View {
    @ObservedObject var preferences: TerminalPreferences
    var body: some View {
        let host = URL(string: preferences.aiBaseURL)?.host ?? "—"
        Text(verbatim: [preferences.aiDisplayProviderName, preferences.aiModel, host].joined(separator: " · "))
            .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
    }
}

struct OpsDeliveryPanel: View {
    let comparison: OpsComparison
    let profiles: [SSHConnectionProfile]
    @ObservedObject var analysis: OpsAnalysis
    @Binding var details: OpsDeliveryDetails
    @State private var preview: OpsReportPreview?
    @State private var scopeConfirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("ops.delivery.privacy")).font(.callout).foregroundStyle(.secondary)
            if details.brand != nil {
                OpsReportLanguage(language: Binding(get: { details.brand?.language ?? .system },
                                                    set: { details.brand?.language = $0 }))
            }
            HStack {
                TextField(L10n.string("ops.delivery.customer"), text: $details.customer)
                TextField(L10n.string("ops.delivery.author"), text: $details.author)
            }.textFieldStyle(.roundedBorder)
            TextField(L10n.string("ops.delivery.notes"), text: $details.notes, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
            Text(L10n.string("ops.delivery.alias")).font(.headline)
            List(comparison.hosts) { item in
                HStack {
                    Text(item.host.currentTitle(profiles) ?? L10n.string("ops.scope.unknown"))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    TextField(item.name, text: Binding(
                        get: { details.aliases[item.id] ?? "" },
                        set: { details.aliases[item.id] = String($0.prefix(80)) }
                    )).frame(width: 260)
                }
            }
            if comparison.hosts.count > 1 {
                Toggle(L10n.format("ops.delivery.scopeConfirm", comparison.hosts.count), isOn: $scopeConfirmed)
            }
            if !analysis.advice.isEmpty {
                Toggle(L10n.string("ops.delivery.approve"), isOn: $analysis.approved)
            }
            HStack {
                Spacer()
                Button(L10n.string("ops.delivery.preview")) {
                    var draft = details
                    draft.includeAdvice = analysis.approved
                    let report = OpsDelivery(comparison: comparison, details: draft, advice: analysis.advice)
                    preview = OpsReportPreview(html: report.html)
                }.buttonStyle(.borderedProminent)
                    .disabled(comparison.hosts.count > 1 && !scopeConfirmed)
            }
        }
        .sheet(item: $preview) { OpsPreviewSheet(report: $0) }
    }
}

struct OpsReportPreview: Identifiable {
    let id = UUID()
    let html: String
}

private struct OpsPreviewSheet: View {
    let report: OpsReportPreview
    @Environment(\.dismiss) private var dismiss
    @State private var error = false
    @State private var webView: WKWebView?

    var body: some View {
        VStack(spacing: 12) {
            OpsPrintableView(html: report.html, loaded: $webView)
            if error { Text(L10n.string("ops.delivery.error")).foregroundStyle(.red) }
            HStack {
                Button(L10n.string("ops.delivery.back")) { dismiss() }
                Spacer()
                Button(L10n.string("ops.delivery.print")) { printReport() }.disabled(webView == nil)
                Button(L10n.string("ops.delivery.save")) { save() }
                    .buttonStyle(.borderedProminent).disabled(webView == nil)
            }
        }.padding().frame(width: 780, height: 610)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MuseTerm-Report.html"
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try report.html.write(to: url, atomically: true, encoding: .utf8); ProductUsage.shared.record(.report); error = false }
        catch { self.error = true }
    }

    private func printReport() {
        guard let webView, let window = webView.window else { return }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.horizontalPagination = .fit
        let operation = webView.printOperation(with: info)
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}

private struct OpsPrintableView: NSViewRepresentable {
    let html: String
    @Binding var loaded: WKWebView?

    func makeCoordinator() -> Coordinator { Coordinator(loaded: $loaded) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var loaded: WKWebView?
        init(loaded: Binding<WKWebView?>) { _loaded = loaded }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = webView }
    }
}
