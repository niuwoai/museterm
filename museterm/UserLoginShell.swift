import Foundation

/// Resolves the macOS account's login shell. Finder- and Dock-launched apps inherit launchd's
/// environment, which usually has no SHELL, so the shell must come from the user account.
enum UserLoginShell {
    static var path: String {
        let bufferSize = sysconf(_SC_GETPW_R_SIZE_MAX)
        guard bufferSize > 0 else { return "/bin/zsh" }

        let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        guard getpwuid_r(getuid(), &entry, buffer, bufferSize, &result) == 0 else {
            return "/bin/zsh"
        }
        let shell = String(cString: entry.pw_shell)
        return shell.isEmpty ? "/bin/zsh" : shell
    }

    static var name: String {
        URL(fileURLWithPath: path).lastPathComponent
    }
}
