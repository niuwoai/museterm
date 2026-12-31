import Foundation

struct OpsDeliveryDetails {
    var customer = ""
    var author = ""
    var notes = ""
    var aliases: [UUID: String] = [:]
    var includeAdvice = false
    var brand: OpsBrand?
}

// Self-contained printable HTML. No shell output, network assets, executable
// markup, machine keys or implicit profile labels cross this boundary.
struct OpsDelivery {
    let comparison: OpsComparison
    let details: OpsDeliveryDetails
    let advice: [OpsAdvice]

    private func escaped(_ value: String) -> String {
        TerminalSecretBoundary.redact(value)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func text(_ key: String) -> String { escaped(L10n.string("ops." + key)) }

    private func time(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    private var rules: String {
        let measured = Set(comparison.findings.compactMap { $0.current?.id })
        let keys: [(OpsTemplate, Set<OpsMeasure>)] = [
            (.resources, [.disk, .inodes, .memory]), (.load, [.load1, .load5, .load15]),
            (.docker, [.docker]), (.nginx, [.nginx]), (.certificate, [.certificate])
        ]
        return keys.compactMap { template, metrics in
            guard !measured.isDisjoint(with: metrics) else { return nil }
            let rule = template == .certificate ? L10n.string("ops.delivery.certRule") : template.hint
            return "<li>\(escaped(rule))</li>"
        }.joined()
    }

    var html: String {
        L10n.$reportBundle.withValue(details.brand?.bundle) { render() }
    }

    private func render() -> String {
        let brand = details.brand ?? OpsBrand()
        let logo = brand.logo.map { "<img alt='' src='data:image/png;base64,\($0.base64EncodedString())'>" } ?? ""
        let company = brand.company.isEmpty && logo.isEmpty ? "MuseTerm" : escaped(brand.company)
        let footer = brand.footer.isEmpty ? "" : "<p class='note'>\(escaped(brand.footer))</p>"
        let styles = Self.styles.replacingOccurrences(of: "#087f77", with: brand.accent.hex)
        let current = comparison.snapshot
        let title = text("delivery.title")
        let summary = comparison.summary
        let baseline = comparison.baseline.map { time($0.startedAt) } ?? L10n.string("ops.baseline.none")
        let total = comparison.hosts.count
        let review = comparison.hosts.filter { $0.host.review }.count
        let incomplete = comparison.hosts.filter { !$0.host.complete }.count
        let notes = details.notes.isEmpty ? "" : "<h2>\(text("delivery.notes"))</h2><p class='note'>\(escaped(details.notes))</p>"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(title)</title><style>\(styles)</style></head><body>
        <header><b>\(logo)\(company)</b><span>\(escaped(details.author))</span></header>
        <h1>\(title)</h1><h2>\(escaped(details.customer))</h2>
        <p>\(time(current.startedAt)) — \(time(current.finishedAt))<br>
        \(text("baseline")) · \(escaped(baseline))</p>
        <div class="cards">\(card(total,"delivery.total"))\(card(review,"delivery.review"))\(card(incomplete,"incomplete"))</div>
        <p>\(escaped(summary))<br>\(escaped(comparison.changes))</p>
        \(notes)
        \(comparison.hosts.map(hostSection).joined())
        <footer><b>\(text("delivery.rules"))</b><ul>\(rules)</ul>\(text("delivery.scope"))\(footer)</footer>
        </body></html>
        """
    }

    private func card(_ value: Int, _ label: String) -> String {
        "<div><strong>\(value)</strong>\(text(label))</div>"
    }

    private func hostSection(_ item: OpsHostComparison) -> String {
        let alias = details.aliases[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = alias.isEmpty ? item.name : "\(item.name) · \(alias)"
        let headings = ["delivery.metric", "baseline", "delivery.current", "delivery.change"]
            .map { "<th>\(text($0))</th>" }.joined()
        let rows = item.findings.map { finding in
            let css = finding.actionable ? "warn" : ""
            return """
            <tr class="\(css)"><td>\(escaped(finding.measure.title))</td>
            <td>\(escaped(finding.prior?.label ?? "—"))</td><td>\(escaped(finding.current?.label ?? "—"))</td>
            <td>\(escaped(finding.trend))</td></tr>
            """
        }.joined()
        let actions = item.findings.filter(\.actionable).map(action).joined()
        return """
        <section><h2>\(escaped(title)) · \(escaped(item.host.status.label))</h2>
        <table><thead><tr>\(headings)</tr></thead><tbody>\(rows)</tbody></table>
        \(actions.isEmpty ? "" : "<h3>\(text("delivery.actions"))</h3>" + actions)</section>
        """
    }

    private func action(_ finding: OpsFinding) -> String {
        var result = "<p><b>\(escaped(finding.measure.title))</b> · \(escaped(finding.current?.check ?? ""))</p>"
        if details.includeAdvice, let item = advice.first(where: { $0.id == finding.id }) {
            result += "<p class='note'>\(text("ai.reviewed")) · \(escaped(item.hypothesis))<br>\(escaped(item.check))</p>"
        }
        return result
    }

    private static let styles = """
    *{box-sizing:border-box}body{margin:0 auto;padding:30px;max-width:980px;font:14px/1.55 -apple-system,system-ui,sans-serif;
    color:#182e45;background:#fff;overflow-wrap:anywhere}header{display:flex;justify-content:space-between;border-top:4px solid #087f77;
    padding-top:14px;color:#087f77;align-items:center;gap:18px}header img{vertical-align:middle;max-height:52px;max-width:170px;margin-right:14px}
    h1{font-size:29px;letter-spacing:-.6px;margin:30px 0 8px}h2{font-size:18px}
    h3{font-size:15px}p{color:#41566a;margin:9px 0}.cards{display:flex;gap:12px;margin:22px 0 12px}
    .cards div{flex:1;border:1px solid #cad9e4;padding:10px 14px;border-radius:9px}
    strong{display:block;font-size:26px;font-variant-numeric:tabular-nums}.note{white-space:pre-wrap;border-left:3px solid #087f77;padding-left:12px}
    section,footer{margin-top:28px;padding-top:8px;border-top:1px solid #cad9e4}footer{font-size:12px;color:#4b6074}
    table{width:100%;border-collapse:collapse;font-size:13px;table-layout:fixed}td,th{text-align:left;padding:9px 6px;vertical-align:top;
    border-bottom:1px solid #e0e8ef;font-variant-numeric:tabular-nums}th{background:#eff4f8;color:#30485d}tr.warn{color:#914300}
    @media screen and (width < 600px){body{padding:14px}.cards{gap:5px}.cards div{padding:6px}td,th{padding:6px 3px;font-size:12px}}
    @page{margin:16mm}@media print{body{padding:0;font-size:11pt}thead{display:table-header-group}
    tr,p,.cards{break-inside:avoid}h2,h3,thead{break-after:avoid}}
    """
}
