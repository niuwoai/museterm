import Foundation

/// Installs production dependencies for a validated plugin package.
/// Prefers `bun install --production --ignore-scripts --no-save` when Bun is available,
/// falling back to `npm install --omit=dev --ignore-scripts --no-audit --no-fund`.
/// Skips dependency installation altogether if `package.json` declares no `dependencies`.
enum TerminalPluginInstaller {
    static let arguments = ["install", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund"]
    static let bunArguments = ["install", "--production", "--ignore-scripts", "--no-save"]

    static func installDependencies(in directory: URL, nodeExecutable: URL) throws {
        if !packageHasDependencies(in: directory) {
            return
        }
        let fm = FileManager.default
        if TerminalPluginRuntime.kind(for: nodeExecutable) == .bun, fm.isExecutableFile(atPath: nodeExecutable.path) {
            try runPackageInstall(executable: nodeExecutable, arguments: bunArguments, in: directory)
            return
        }
        if let bun = TerminalPluginRuntime.detectBunExecutable() {
            try runPackageInstall(executable: bun, arguments: bunArguments, in: directory)
            return
        }
        let npm = nodeExecutable.deletingLastPathComponent().appendingPathComponent("npm")
        guard fm.isExecutableFile(atPath: nodeExecutable.path),
              fm.isExecutableFile(atPath: npm.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.node"))
        }
        try runPackageInstall(executable: npm, arguments: arguments, in: directory)
    }

    static func packageHasDependencies(in directory: URL) -> Bool {
        let packageURL = directory.appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: packageURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let deps = json["dependencies"] as? [String: Any] else { return false }
        return !deps.isEmpty
    }

    private static func runPackageInstall(executable: URL, arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = [
            "PATH": "\(executable.deletingLastPathComponent().path):/usr/bin:/bin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "npm_config_ignore_scripts": "true",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let reason = text.trimmingCharacters(in: .whitespacesAndNewlines)
            throw TerminalPluginError.failed(String(reason.prefix(400)))
        }
    }
}
