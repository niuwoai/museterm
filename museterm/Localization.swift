import Foundation

nonisolated enum L10n {
    // Scoped to a single report render. Never change the app's language.
    @TaskLocal static var reportBundle: Bundle?

    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: reportBundle ?? .main, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), arguments: arguments)
    }
}
