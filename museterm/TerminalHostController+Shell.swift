import Foundation

struct LocalShellLaunchDescriptor {
    let executable: String
    let args: [String]
    let execName: String
    let environment: [String]
    let shellName: String
}

extension TerminalHostController {
    private static func loginShell() -> String {
        UserLoginShell.path
    }

    static func localShellLaunchDescriptor(profile: TerminalProfile? = nil) -> LocalShellLaunchDescriptor {
        let clean = profile?.normalized
        let shellPath = resolveShellExecutable(kind: clean?.shell ?? .login, customPath: clean?.customShellPath ?? "")
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent
        var environment = environmentDictionary(shellPath: shellPath)
        // App 进程继承的 SHELL 是系统登录 shell；profile 选了别的 shell（如 fish）时必须改成
        // 实际启动的那个，否则集成脚本按 $SHELL 上报，标签会误显示成 zsh。
        environment["SHELL"] = shellPath
        applyProfileEnvironment(clean, into: &environment)
        var args: [String] = []
        var execName = "-" + shellName

        switch shellName {
        case "bash":
            if let rcfile = installBashIntegration(environment: &environment) {
                args = ["--rcfile", rcfile.path, "-i"]
                execName = shellName
            }
        case "fish":
            if let script = installFishIntegration(environment: &environment) {
                args = ["-C", "source \(fishSingleQuoted(script.path))"]
            }
        default:
            break
        }

        return LocalShellLaunchDescriptor(
            executable: shellPath,
            args: args,
            execName: execName,
            environment: environmentArray(from: environment),
            shellName: shellName
        )
    }

    /// 按 profile 指定的 shell 类型解析可执行文件路径；找不到时回落系统登录 shell。
    private static func resolveShellExecutable(kind: ProfileShellKind, customPath: String) -> String {
        switch kind {
        case .login:
            return loginShell()
        case .zsh:
            return firstExecutable(["/bin/zsh", "/usr/bin/zsh", "/opt/homebrew/bin/zsh", "/usr/local/bin/zsh"])
                ?? "/bin/zsh"
        case .bash:
            return firstExecutable(["/opt/homebrew/bin/bash", "/usr/local/bin/bash", "/bin/bash", "/usr/bin/bash"])
                ?? "/bin/bash"
        case .fish:
            return firstExecutable(["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"])
                ?? loginShell()
        case .custom:
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return firstExecutable([trimmed]) ?? loginShell()
        }
    }

    private static func firstExecutable(_ candidates: [String]) -> String? {
        candidates.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 把 profile 的自定义环境变量与 prompt 相关变量注入环境字典。
    /// prompt 差异全走环境变量，集成脚本保持共享静态文件。
    private static func applyProfileEnvironment(_ profile: TerminalProfile?, into environment: inout [String: String]) {
        guard let profile else { return }
        for (key, value) in profile.environment {
            environment[key] = value
        }
        // .system 不设置 style 变量，集成脚本的 prompt 分派整体跳过，用户 PS1 保持不变。
        if profile.promptStyle != .system {
            environment["MUSETERM_PROFILE_PROMPT_STYLE"] = profile.promptStyle.rawValue
            if profile.promptStyle == .custom, !profile.customPrompt.isEmpty {
                environment["MUSETERM_PROFILE_CUSTOM_PROMPT"] = profile.customPrompt
            }
        }
    }

    static func environmentArray(shellPath: String?) -> [String] {
        environmentArray(from: environmentDictionary(shellPath: shellPath))
    }

    private static func environmentDictionary(shellPath: String?) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["MUSETERM_AGENT_CONTEXT"] = nil
        environment["QTERM_AGENT_CONTEXT"] = nil
        environment["TERM"] = "xterm-256color"
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        environment["MUSETERM_TERMINAL"] = "1"
        for (key, value) in TerminalGraphicsPolicy.environmentVariables(appVersion: AppVersion.value) {
            environment[key] = value
        }
        environment["POWERLEVEL9K_INSTANT_PROMPT"] = environment["POWERLEVEL9K_INSTANT_PROMPT"] ?? "off"
        environment["MUSETERM_ORIGINAL_XDG_CACHE_HOME"] = environment["XDG_CACHE_HOME"] ?? ""
        environment["XDG_CACHE_HOME"] = museTermShellCacheDirectory()
        if let shellPath {
            installLocalShellIntegrationIfSupported(shellPath: shellPath, environment: &environment)
        }
        return environment
    }

    private static func environmentArray(from environment: [String: String]) -> [String] {
        return environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    }

    private static func installLocalShellIntegrationIfSupported(
        shellPath: String,
        environment: inout [String: String]
    ) {
        guard URL(fileURLWithPath: shellPath).lastPathComponent == "zsh" else { return }
        let integrationDirectory = museTermShellIntegrationDirectory(for: "zsh")
        let originalZDOTDIR = environment["ZDOTDIR"]?.isEmpty == false
            ? environment["ZDOTDIR"]!
            : FileManager.default.homeDirectoryForCurrentUser.path

        do {
            try createZshIntegrationFiles(in: integrationDirectory)
            environment["MUSETERM_REAL_ZDOTDIR"] = originalZDOTDIR
            environment["MUSETERM_SHELL_INTEGRATION"] = "zsh"
            environment["ZDOTDIR"] = integrationDirectory.path
        } catch {
            NSLog("MuseTerm shell integration disabled: \(error.localizedDescription)")
        }
    }

    private static func installBashIntegration(environment: inout [String: String]) -> URL? {
        let integrationDirectory = museTermShellIntegrationDirectory(for: "bash")
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        do {
            try FileManager.default.createDirectory(at: integrationDirectory, withIntermediateDirectories: true)
            let rcfile = integrationDirectory.appendingPathComponent("museterm.bashrc")
            try writeShellIntegrationFile(rcfile, contents: bashIntegrationScript())
            environment["MUSETERM_REAL_HOME"] = home
            environment["MUSETERM_SHELL_INTEGRATION"] = "bash"
            return rcfile
        } catch {
            NSLog("MuseTerm bash integration disabled: \(error.localizedDescription)")
            return nil
        }
    }

    private static func installFishIntegration(environment: inout [String: String]) -> URL? {
        let integrationDirectory = museTermShellIntegrationDirectory(for: "fish")

        do {
            try FileManager.default.createDirectory(at: integrationDirectory, withIntermediateDirectories: true)
            let script = integrationDirectory.appendingPathComponent("museterm.fish")
            try writeShellIntegrationFile(script, contents: fishIntegrationScript())
            environment["MUSETERM_SHELL_INTEGRATION"] = "fish"
            return script
        } catch {
            NSLog("MuseTerm fish integration disabled: \(error.localizedDescription)")
            return nil
        }
    }

    private static func museTermShellIntegrationDirectory(for shellName: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MuseTerm", isDirectory: true)
            .appendingPathComponent("ShellIntegration", isDirectory: true)
            .appendingPathComponent(shellName, isDirectory: true)
    }

    private static func createZshIntegrationFiles(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try writeShellIntegrationFile(
            directory.appendingPathComponent(".zshenv"),
            contents: sourceOriginalZshFile(".zshenv")
        )
        try writeShellIntegrationFile(
            directory.appendingPathComponent(".zprofile"),
            contents: sourceOriginalZshFile(".zprofile")
        )
        try writeShellIntegrationFile(
            directory.appendingPathComponent(".zlogin"),
            contents: sourceOriginalZshFile(".zlogin")
        )
        try writeShellIntegrationFile(
            directory.appendingPathComponent(".zshrc"),
            contents: zshrcIntegrationScript()
        )
    }

    private static func sourceOriginalZshFile(_ filename: String) -> String {
        """
        # Generated by MuseTerm. Do not edit; your original \(filename) is sourced below.
        if [[ -n "${MUSETERM_REAL_ZDOTDIR:-}" && -r "${MUSETERM_REAL_ZDOTDIR}/\(filename)" ]]; then
          source "${MUSETERM_REAL_ZDOTDIR}/\(filename)"
        fi

        """
    }

    private static func zshrcIntegrationScript() -> String {
        sourceOriginalZshFile(".zshrc")
            + posixContextIntegrationFunctions
            + """
            if [[ -z "${MUSETERM_DISABLE_SHELL_INTEGRATION:-}" ]]; then
              _museterm_emit_start() {
                local muse_cmd_hex
                muse_cmd_hex=$(printf '%s' "$1" | od -An -tx1 | tr -d ' \\n')
                printf '\\033]777;MuseTerm;start=%s\\a' "$muse_cmd_hex"
              }
              _museterm_preexec() {
                _museterm_emit_start "$1"
              }
              _museterm_precmd() {
                local muse_status=$?
                printf '\\033]777;MuseTerm;end=%d\\a' "$muse_status"
                _museterm_emit_context
              }
              typeset -ga preexec_functions
              preexec_functions=(${preexec_functions:#_museterm_preexec})
              preexec_functions=(_museterm_preexec $preexec_functions)
              typeset -ga precmd_functions
              precmd_functions=(${precmd_functions:#_museterm_precmd})
              precmd_functions=(_museterm_precmd $precmd_functions)
            fi
            _museterm_emit_context

            """
            + zshProfilePromptScript()
    }

    /// 按 profile 的 prompt 风格设置 PROMPT；仅当 MUSETERM_PROFILE_PROMPT_STYLE 非空时生效，
    /// 因此系统默认（.system）不会改动用户 PS1。
    private static func zshProfilePromptScript() -> String {
        """
        if [[ -z "${MUSETERM_DISABLE_SHELL_INTEGRATION:-}" && -n "${MUSETERM_PROFILE_PROMPT_STYLE:-}" ]]; then
          setopt prompt_subst 2>/dev/null
          _museterm_git_branch() { git rev-parse --abbrev-ref HEAD 2>/dev/null }
          case "$MUSETERM_PROFILE_PROMPT_STYLE" in
            minimal) PROMPT='%1~ ❯ ' ;;
            path) PROMPT='%n@%m %~ %# ' ;;
            git) PROMPT='%~ $(_museterm_git_branch)%# ' ;;
            twoLine) PROMPT=$'%~\\n%# ' ;;
            custom) [[ -n "${MUSETERM_PROFILE_CUSTOM_PROMPT:-}" ]] && PROMPT="$MUSETERM_PROFILE_CUSTOM_PROMPT" ;;
          esac
        fi

        """
    }

    private static func bashIntegrationScript() -> String {
        """
        # Generated by MuseTerm. Do not edit; user bash startup files are sourced below.
        if [[ -z "${MUSETERM_BASH_CONFIG_LOADED:-}" ]]; then
          export MUSETERM_BASH_CONFIG_LOADED=1
          _museterm_home="${MUSETERM_REAL_HOME:-$HOME}"
          if [[ -r "${_museterm_home}/.bash_profile" ]]; then
            source "${_museterm_home}/.bash_profile"
          elif [[ -r "${_museterm_home}/.bash_login" ]]; then
            source "${_museterm_home}/.bash_login"
          elif [[ -r "${_museterm_home}/.profile" ]]; then
            source "${_museterm_home}/.profile"
          elif [[ -r "${_museterm_home}/.bashrc" ]]; then
            source "${_museterm_home}/.bashrc"
          fi
          unset _museterm_home
        fi

        """
            + posixContextIntegrationFunctions
            + """

        if [[ -z "${MUSETERM_DISABLE_SHELL_INTEGRATION:-}" ]]; then
          _museterm_prompt_command() {
            local muse_status=$?
            printf '\\033]777;MuseTerm;end=%d\\a' "$muse_status"
            _museterm_emit_context
            return "$muse_status"
          }
          case ";${PROMPT_COMMAND:-};" in
            *";_museterm_prompt_command;"*) ;;
            *) PROMPT_COMMAND="_museterm_prompt_command${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
          esac
        fi
        _museterm_emit_context

        """
            + bashProfilePromptScript()
    }

    private static func bashProfilePromptScript() -> String {
        """
        if [[ -z "${MUSETERM_DISABLE_SHELL_INTEGRATION:-}" && -n "${MUSETERM_PROFILE_PROMPT_STYLE:-}" ]]; then
          _museterm_git_branch() { git rev-parse --abbrev-ref HEAD 2>/dev/null; }
          case "$MUSETERM_PROFILE_PROMPT_STYLE" in
            minimal) PS1='\\W ❯ ' ;;
            path) PS1='\\u@\\h \\w \\$ ' ;;
            git) PS1='\\w $(_museterm_git_branch)\\$ ' ;;
            twoLine) PS1='\\w\\n\\$ ' ;;
            custom) [[ -n "${MUSETERM_PROFILE_CUSTOM_PROMPT:-}" ]] && PS1="$MUSETERM_PROFILE_CUSTOM_PROMPT" ;;
          esac
        fi

        """
    }

    private static func fishIntegrationScript() -> String {
        """
        # Generated by MuseTerm. Do not edit.
        if not set -q MUSETERM_DISABLE_SHELL_INTEGRATION
            function _museterm_hex
                printf '%s' "$argv[1]" | od -An -tx1 | tr -d ' \\n'
            end
            function _museterm_emit_context
                set -l muse_cwd_hex (_museterm_hex "$PWD")
                set -l muse_user_hex (_museterm_hex (id -un 2>/dev/null))
                set -l muse_uid (id -u 2>/dev/null)
                set -l muse_host_hex (_museterm_hex (hostname 2>/dev/null))
                set -l muse_shell_hex (_museterm_hex "$SHELL")
                printf '\\033]777;MuseTerm;context=%s,%s,%s,%s,%s\\a' "$muse_cwd_hex" "$muse_user_hex" "$muse_uid" "$muse_host_hex" "$muse_shell_hex"
            end
            functions -e _museterm_preexec 2>/dev/null
            function _museterm_preexec --on-event fish_preexec
                set -l muse_cmd_hex (printf '%s' "$argv[1]" | od -An -tx1 | tr -d ' \\n')
                printf '\\033]777;MuseTerm;start=%s\\a' $muse_cmd_hex
            end
            functions -e _museterm_postexec 2>/dev/null
            function _museterm_postexec --on-event fish_postexec
                set -l muse_status $status
                printf '\\033]777;MuseTerm;end=%d\\a' $muse_status
                _museterm_emit_context
                return $muse_status
            end
            _museterm_emit_context
        end

        """
            + fishProfilePromptScript()
    }

    private static let posixContextIntegrationFunctions = """
        _museterm_hex() { printf '%s' "$1" | od -An -tx1 | tr -d ' \\n'; }
        _museterm_emit_context() {
          local muse_cwd_hex muse_user_hex muse_uid muse_host_hex muse_shell_hex
          muse_cwd_hex=$(_museterm_hex "${PWD:-}")
          muse_user_hex=$(_museterm_hex "$(id -un 2>/dev/null)")
          muse_uid=$(id -u 2>/dev/null)
          muse_host_hex=$(_museterm_hex "$(hostname 2>/dev/null)")
          muse_shell_hex=$(_museterm_hex "${SHELL:-}")
          printf '\\033]777;MuseTerm;context=%s,%s,%s,%s,%s\\a' "$muse_cwd_hex" "$muse_user_hex" "$muse_uid" "$muse_host_hex" "$muse_shell_hex"
        }

        """

    private static func fishProfilePromptScript() -> String {
        """
        if not set -q MUSETERM_DISABLE_SHELL_INTEGRATION; and set -q MUSETERM_PROFILE_PROMPT_STYLE
            switch $MUSETERM_PROFILE_PROMPT_STYLE
                case minimal
                    function fish_prompt; printf '%s ❯ ' (prompt_pwd); end
                case path
                    function fish_prompt; printf '%s@%s %s > ' (whoami) (hostname -s) (pwd); end
                case git
                    function fish_prompt
                        set -l muse_branch (git rev-parse --abbrev-ref HEAD 2>/dev/null)
                        printf '%s %s> ' (pwd) "$muse_branch "
                    end
                case twoLine
                    function fish_prompt; printf '%s\\n> ' (pwd); end
                case custom
                    if set -q MUSETERM_PROFILE_CUSTOM_PROMPT; eval $MUSETERM_PROFILE_CUSTOM_PROMPT; end
            end
        end

        """
    }

    private static func fishSingleQuoted(_ value: String) -> String {
        "'" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        + "'"
    }

    private static func writeShellIntegrationFile(_ url: URL, contents: String) throws {
        if let existing = try? String(contentsOf: url, encoding: .utf8), existing == contents {
            return
        }
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func museTermShellCacheDirectory() -> String {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = base
            .appendingPathComponent("MuseTerm", isDirectory: true)
            .appendingPathComponent("ShellCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        removePowerlevelInstantPromptCache(in: url)
        return url.path
    }

    private static func removePowerlevelInstantPromptCache(in directory: URL) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else {
            return
        }
        for url in urls where url.lastPathComponent.hasPrefix("p10k-instant-prompt-") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
