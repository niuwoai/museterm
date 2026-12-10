import CoreGraphics

/// Packs short settings chips (currently model candidates) into balanced rows
/// instead of one horizontal scroller. The estimate is deliberately rough: it
/// only decides where a line breaks, while each chip keeps its intrinsic size
/// and truncates from the middle when a row is genuinely too narrow.
nonisolated enum SettingsChipLayout {
    static func balancedRows(_ items: [String], availableWidth: CGFloat,
                             chipPadding: CGFloat = 16, spacing: CGFloat = 6) -> [[String]] {
        guard !items.isEmpty, availableWidth > 0 else { return items.isEmpty ? [] : [items] }
        // Chips are shorter in practice than a monospace estimate suggests.
        let estimate = { (item: String) in CGFloat(item.count) * 6.5 + chipPadding }
        let widthOf = { (row: [String]) in row.reduce(0) { $0 + estimate($1) + spacing } }
        let targetRows = max(1, min(items.count,
            Int((widthOf(items) / availableWidth).rounded(.up))))
        let targetWidth = availableWidth / CGFloat(targetRows)
        // Fill shorter chips first so long names do not strand half-empty rows.
        var rows: [[String]] = []
        for item in items.sorted(by: { estimate($0) < estimate($1) }) {
            if let index = rows.firstIndex(where: {
                widthOf($0) + estimate(item) + spacing <= min(targetWidth, availableWidth)
            }) {
                rows[index].append(item)
            } else if let index = rows.indices.last,
                      widthOf(rows[index]) + estimate(item) + spacing <= availableWidth {
                rows[index].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows
    }
}
