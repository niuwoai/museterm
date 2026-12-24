import Foundation

enum MuseTermCLIInstaller {
    /// Test-only override; mirrors MUSETERM_PLUGIN_TEST_ROOT so UI tests never touch the real CLI.
    static var installDirectory: URL {
        #if DEBUG
        if let root = ProcessInfo.processInfo.environment["MUSETERM_CLI_TEST_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true)
    }

    static var installURL: URL {
        installDirectory.appendingPathComponent("museterm")
    }

    static var installPath: String {
        installURL.path
    }

    static var supportPath: String {
        TerminalToolPaths.rootDirectory.path
    }

    enum InstalledFileState: Equatable {
        case missing
        case museTerm(version: String?)
        case foreign
        case directory
    }

    /// What Settings should offer for the CLI at the install path.
    enum Status: Equatable {
        case missing
        case foreign
        case directory
        case current(version: String?)
        case updateAvailable(version: String?)
        case newerInstalled(version: String?)
    }

    /// Header written by every MuseTerm CLI build. Used to tell our script apart from a
    /// different program the user or a package manager placed at the same path.
    static let scriptMarker = "# MuseTerm CLI and MCP bridge."

    static func status(at url: URL = installURL) -> Status {
        switch installedFileState(at: url) {
        case .missing:
            return .missing
        case .foreign:
            return .foreign
        case .directory:
            return .directory
        case .museTerm(let version):
            let manager = FileManager.default
            let executable = manager.isExecutableFile(atPath: url.path)
            guard let installed = try? String(contentsOf: url, encoding: .utf8) else {
                return .updateAvailable(version: version)
            }
            if installed == script && executable {
                return .current(version: version)
            }
            if let version, compareVersions(version, AppVersion.value) == .orderedDescending {
                return .newerInstalled(version: version)
            }
            return .updateAvailable(version: version)
        }
    }

    static func installedFileState(at url: URL = installURL) -> InstalledFileState {
        let manager = FileManager.default
        // Check the path entry itself first: fileExists follows links, so a dangling link
        // would otherwise look missing and be replaced without the overwrite confirmation.
        // A directory or a symlink is never replaced silently either: updating would fail or
        // sever a link the user created on purpose.
        guard !isSymbolicLink(url) else { return .foreign }
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .missing }
        guard !isDirectory.boolValue else { return .directory }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8),
              text.contains(scriptMarker) else { return .foreign }
        return .museTerm(version: embeddedVersion(in: text))
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
        }
    }

    static func embeddedVersion(in text: String) -> String? {
        let prefix = "VERSION = \""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix(prefix), line.hasSuffix("\"") else { continue }
            let value = line.dropFirst(prefix.count).dropLast()
            return value.isEmpty ? nil : String(value)
        }
        return nil
    }

    /// Compares the version scheme this app ships (`1.274.0-rc7`). Returns nil when either
    /// side is not a version this scheme can understand.
    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult? {
        guard let left = parseVersion(lhs), let right = parseVersion(rhs) else { return nil }
        for (a, b) in zip(left.numbers, right.numbers) where a != b {
            return a < b ? .orderedAscending : .orderedDescending
        }
        switch (left.prerelease, right.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case (let a?, let b?):
            return comparePrerelease(a, b)
        }
    }

    private struct ParsedVersion {
        let numbers: [Int]
        let prerelease: String?
    }

    private static func parseVersion(_ value: String) -> ParsedVersion? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = parts[0].split(separator: ".")
        guard (1...3).contains(core.count) else { return nil }
        var numbers: [Int] = []
        for part in core {
            guard let number = Int(part), number >= 0 else { return nil }
            numbers.append(number)
        }
        while numbers.count < 3 { numbers.append(0) }
        return ParsedVersion(numbers: numbers, prerelease: parts.count > 1 ? String(parts[1]) : nil)
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").map(String.init)
        let right = rhs.split(separator: ".").map(String.init)
        for (a, b) in zip(left, right) {
            let result = comparePrereleaseSegment(a, b)
            if result != .orderedSame { return result }
        }
        if left.count == right.count { return .orderedSame }
        return left.count < right.count ? .orderedAscending : .orderedDescending
    }

    private static func comparePrereleaseSegment(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let (leftPrefix, leftNumber) = splitTrailingNumber(lhs)
        let (rightPrefix, rightNumber) = splitTrailingNumber(rhs)
        if leftPrefix != rightPrefix {
            return leftPrefix < rightPrefix ? .orderedAscending : .orderedDescending
        }
        switch (leftNumber, rightNumber) {
        case (let a?, let b?):
            return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedAscending
        case (_, nil):
            return .orderedDescending
        }
    }

    private static func splitTrailingNumber(_ value: String) -> (String, Int?) {
        let digits = String(value.reversed().prefix { $0.isNumber }.reversed())
        let prefix = String(value.dropLast(digits.count))
        return (prefix, digits.isEmpty ? nil : Int(digits))
    }

    static func installedVersion(at url: URL = installURL) -> String? {
        guard case .museTerm(let version) = installedFileState(at: url) else { return nil }
        return version
    }

    static func isInstalled() -> Bool {
        isInstalled(at: installURL)
    }

    static func isInstalled(at url: URL) -> Bool {
        installedFileState(at: url) != .missing
    }

    /// True when the installed script differs from the one this app version ships,
    /// is not executable, or cannot be read.
    static func isUpdateAvailable() -> Bool {
        isUpdateAvailable(at: installURL)
    }

    static func isUpdateAvailable(at url: URL) -> Bool {
        if case .updateAvailable = status(at: url) { return true }
        return false
    }

    static func install() throws {
        try install(at: installURL)
    }

    static func install(at url: URL) throws {
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        var directoryIsDirectory: ObjCBool = false
        let directoryExists = manager.fileExists(atPath: directory.path, isDirectory: &directoryIsDirectory)
        if directoryExists && !directoryIsDirectory.boolValue {
            throw CLIInstallError.notAFile(directory.path)
        }
        // Create a missing directory with explicit permissions instead of inheriting a
        // permissive umask; an existing directory is left exactly as the user configured it.
        try manager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: directoryExists ? nil : [.posixPermissions: 0o755]
        )
        var isDirectory: ObjCBool = false
        if manager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            throw CLIInstallError.notAFile(url.path)
        }
        // Stage an executable next to the destination, then rename it over the old script.
        // The old file stays intact if writing, chmod or rename fails.
        let staged = directory.appendingPathComponent(".museterm-\(UUID().uuidString).tmp")
        defer { try? manager.removeItem(at: staged) }
        try Data(script.utf8).write(to: staged, options: .withoutOverwriting)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        var renameError: Int32 = 0
        let renamed = staged.withUnsafeFileSystemRepresentation { from in
            url.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return false }
                guard rename(from, to) == 0 else {
                    renameError = errno
                    return false
                }
                return true
            }
        }
        guard renamed else {
            throw CLIInstallError.writeFailed(url.path, renameError)
        }
        guard manager.isExecutableFile(atPath: url.path) else {
            throw CLIInstallError.verificationFailed(url.path)
        }
    }

    enum CLIInstallError: LocalizedError {
        case notAFile(String)
        case writeFailed(String, Int32)
        case verificationFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAFile(let path):
                return "Cannot install the MuseTerm CLI: \(path) is a directory."
            case .writeFailed(let path, let code):
                return "Cannot install the MuseTerm CLI at \(path): \(String(cString: strerror(code)))."
            case .verificationFailed(let path):
                return "Cannot install the MuseTerm CLI: \(path) is not executable after writing."
            }
        }
    }

    static func prepareMobileControl(at root: URL) throws -> (stateDirectory: URL, helper: URL) {
        let manager = FileManager.default
        let stateDirectory = root.appendingPathComponent("Runtime", isDirectory: true)
        for directory in [root, stateDirectory] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        let helper = root.appendingPathComponent("museterm-control-mcp")
        // Atomic replacement keeps a stale or symlinked executable from being followed.
        try Data(mobileControlScript.utf8).write(to: helper, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        return (stateDirectory, helper)
    }

    static let scriptDefinitions = makeDefinitions(mobileControlOnly: false)
    static let script = scriptDefinitions + "\n" + commandDispatch
    static let mobileControlScript = makeDefinitions(mobileControlOnly: true) + "\n" + commandDispatch

    private static func makeDefinitions(mobileControlOnly: Bool) -> String {
        #"""
#!/usr/bin/env ruby
# MuseTerm CLI and MCP bridge.
# Installed by MuseTerm. Safe to replace on app updates.

require "json"
require "securerandom"
require "fileutils"
require "time"
require "shellwords"
require "timeout"
require "open3"

# MCP hosts spawn us with a bare environment, so LANG is often unset and Ruby falls back to
# US-ASCII. Any non-ASCII tab title or path then raises before we get a chance to answer.
Encoding.default_external = Encoding::UTF_8
Encoding.default_internal = nil
STDIN.set_encoding(Encoding::UTF_8)
STDOUT.set_encoding(Encoding::UTF_8)
ARGV.map! { |arg| arg.dup.force_encoding(Encoding::UTF_8) }

ROOT = File.expand_path("~/Library/Application Support/MuseTerm/Tools")
LEGACY_ROOT = File.expand_path("~/Library/Application Support/QTerm/Tools")
ROOT.replace(LEGACY_ROOT) if !File.exist?(ROOT) && File.exist?(LEGACY_ROOT)
# Bumped by the app build; `museterm --version` and Settings use this to detect stale installs.
VERSION = "\#(AppVersion.value)"
STATE = File.join(ROOT, "state.json")
REQUESTS = File.join(ROOT, "requests")
RESPONSES = File.join(ROOT, "responses")
CLIENT_ID = "\#(mobileControlOnly ? TerminalToolAccess.mobileControlClientID : TerminalToolAccess.builtInClientID)"
MOBILE_CONTROL_ONLY = \#(mobileControlOnly ? "true" : "false")
CONTROL_ID = SecureRandom.uuid
CONTROLLED_TABS = {}
MCP_WRITE_LOCK = Mutex.new
KEYCHAIN_SERVICE = "im.some.museterm.tool-access"

def ensure_dirs
  FileUtils.mkdir_p(REQUESTS)
  FileUtils.mkdir_p(RESPONSES)
  FileUtils.chmod(0o700, [ROOT, REQUESTS, RESPONSES])
end

MOBILE_CONTROL_TOKEN_FILE = File.expand_path("\#(TerminalToolAccess.mobileControlTokenFileName)", File.dirname(__FILE__))
CLI_ACCESS_TOKEN_FILE = File.join(ROOT, "\#(TerminalToolAccess.builtInClientTokenFileName)")
ACCESS_TOKEN_MUTEX = Mutex.new
ACCESS_TOKEN_CACHE = { value: nil, denied_until: 0.0 }
ACCESS_TOKEN_DENIED_COOLDOWN_SECONDS = (ENV["MUSETERM_KEYCHAIN_COOLDOWN_SECONDS"] || "30").to_f
ACCESS_TOKEN_MISSING_COOLDOWN_SECONDS = (ENV["MUSETERM_KEYCHAIN_MISSING_COOLDOWN_SECONDS"] || "5").to_f
KEYCHAIN_LOCK_TIMEOUT_SECONDS = (ENV["MUSETERM_KEYCHAIN_LOCK_TIMEOUT_SECONDS"] || "2.5").to_f
KEYCHAIN_ITEM_NOT_FOUND_EXIT = 44

def clear_access_token_cache(reset_cooldown: false)
  ACCESS_TOKEN_MUTEX.synchronize do
    ACCESS_TOKEN_CACHE[:value] = nil
    ACCESS_TOKEN_CACHE[:denied_until] = 0.0 if reset_cooldown
  end
end

def read_private_token_file(path)
  dir = File.dirname(path)
  dir_info = File.lstat(dir)
  return nil unless dir_info.directory? && !dir_info.symlink? && dir_info.uid == Process.uid && (dir_info.mode & 0o077).zero?
  File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
    info = file.stat
    return nil unless info.file? && info.uid == Process.uid && (info.mode & 0o077).zero? && info.size > 0 && info.size <= 512
    token = file.read(513).to_s.strip
    return nil if token.empty? || token.bytesize > 256
    token
  end
rescue Errno::ENOENT, SystemCallError
  nil
end

def read_mobile_control_token
  read_private_token_file(MOBILE_CONTROL_TOKEN_FILE)
end

def with_keychain_lookup_lock
  lock_file = nil
  begin
    ensure_dirs
    lock_path = File.join(ROOT, ".keychain-lookup.lock")
    lock_file = File.open(lock_path, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600)
    info = lock_file.stat
    unless info.file? && info.uid == Process.uid && (info.mode & 0o077).zero?
      return :busy
    end
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + [KEYCHAIN_LOCK_TIMEOUT_SECONDS, 0.0].max
    locked = false
    loop do
      if lock_file.flock(File::LOCK_EX | File::LOCK_NB)
        locked = true
        break
      end
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.05
    end
    return :busy unless locked
  rescue SystemCallError
    return :busy
  end
  yield
ensure
  if lock_file
    lock_file.flock(File::LOCK_UN) rescue nil
    lock_file.close rescue nil
  end
end

def access_token(force_refresh: false)
  # Mobile control uses an ephemeral 0600 runtime token written by MuseTerm and
  # never invokes `/usr/bin/security` or touches the macOS Login Keychain.
  return read_mobile_control_token if MOBILE_CONTROL_ONLY

  ACCESS_TOKEN_MUTEX.synchronize do
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    return ACCESS_TOKEN_CACHE[:value] if !force_refresh && ACCESS_TOKEN_CACHE[:value]

    # Prefer the hardened 0600 private token file inside the 0700 Tools directory
    # so App upgrades never trigger Keychain ACL prompts or -67049 failures.
    if (file_token = read_private_token_file(CLI_ACCESS_TOKEN_FILE))
      ACCESS_TOKEN_CACHE[:value] = file_token
      ACCESS_TOKEN_CACHE[:denied_until] = 0.0
      return file_token
    end

    return nil if !force_refresh && now < ACCESS_TOKEN_CACHE[:denied_until]

    result = with_keychain_lookup_lock do
      found_token = nil
      saw_access_error = false
      [CLIENT_ID, "qterm-cli"].each do |account|
        output, _error, status = Open3.capture3(
          "security", "find-generic-password", "-s", KEYCHAIN_SERVICE, "-a", account, "-w"
        )
        if status.success? && !output.strip.empty?
          found_token = output.strip
          break
        end
        if status.exitstatus != KEYCHAIN_ITEM_NOT_FOUND_EXIT
          # User denied or Keychain is locked; stop immediately rather than
          # triggering another password prompt for the legacy account.
          saw_access_error = true
          break
        end
      end
      { token: found_token, saw_access_error: saw_access_error }
    end

    after = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    return nil if result == :busy

    if result[:token]
      ACCESS_TOKEN_CACHE[:value] = result[:token]
      ACCESS_TOKEN_CACHE[:denied_until] = 0.0
      return result[:token]
    end

    ACCESS_TOKEN_CACHE[:value] = nil
    cooldown = result[:saw_access_error] ? ACCESS_TOKEN_DENIED_COOLDOWN_SECONDS : ACCESS_TOKEN_MISSING_COOLDOWN_SECONDS
    ACCESS_TOKEN_CACHE[:denied_until] = after + [cooldown, 0.0].max
    nil
  end
end

def environment_mcp_token
  return nil if MOBILE_CONTROL_ONLY
  token = ENV["MUSETERM_MCP_TOKEN"].to_s
  token.empty? ? nil : token
end

# Stable reason codes for read paths. Callers must branch on these instead of matching prose:
# the message text is localised and redaction-sensitive, the code is contract.
module ToolErrorCodes
  STATE_MISSING = "tool_state_missing"
  STATE_STALE = "tool_state_stale"
  STATE_UNREADABLE = "tool_state_unreadable"
  TAB_NOT_FOUND = "tool_tab_not_found"
  APP_NOT_RESPONDING = "tool_app_not_responding"
  APP_REQUEST_FAILED = "tool_app_request_failed"
end

class ToolError < StandardError
  attr_reader :code, :detail

  def initialize(code, message, detail = nil)
    @code = code
    @detail = detail
    super(message)
  end

  # Machine-readable companion so an agent never has to parse a sentence.
  def to_payload
    payload = { "errorCode" => code, "error" => message }
    detail.is_a?(Hash) ? payload.merge(detail) : payload
  end
end

def raise_control_response_error!(response)
  message = response["error"] || "request failed"
  release_reason = response["releaseReason"] || response["aiLastLeaseReleaseReason"]
  denied_reason = response["resumeDeniedReason"]
  has_control_meta = !release_reason.nil? || !denied_reason.nil? ||
    !response["previousOwnerMatches"].nil? || !response["humanIntervened"].nil? ||
    !response["canAutoReacquire"].nil?
  raise(message) unless has_control_meta

  code = denied_reason ? "lease_resume_denied" : "lease_control_lost"
  detail = {
    "tabID" => response["tabID"],
    "aiControlled" => response["aiControlled"],
    "aiLeaseID" => response["aiLeaseID"],
    "aiLeaseExpiresAt" => response["aiLeaseExpiresAt"],
    "aiLastLeaseReleaseReason" => response["aiLastLeaseReleaseReason"],
    "release_reason" => release_reason,
    "previous_owner_matches" => response["previousOwnerMatches"],
    "human_intervened" => response["humanIntervened"],
    "can_auto_reacquire" => response["canAutoReacquire"],
    "resume_denied_reason" => denied_reason
  }.compact
  raise ToolError.new(code, message, detail)
end

def state_age_seconds
  return nil unless File.file?(STATE)
  Time.now.to_f - File.mtime(STATE).to_f
rescue StandardError
  nil
end

TOOL_STATE_STALE_SECONDS = 60

def read_state
  unless File.file?(STATE)
    raise ToolError.new(
      ToolErrorCodes::STATE_MISSING,
      "MuseTerm is not publishing tool state yet. Open MuseTerm first."
    )
  end

  begin
    raw = File.read(STATE)
  rescue SystemCallError, IOError => error
    raise ToolError.new(
      ToolErrorCodes::STATE_UNREADABLE,
      "MuseTerm tool state exists but could not be read: #{error.message}",
      "path" => STATE
    )
  end

  begin
    state = JSON.parse(raw)
  rescue JSON::ParserError => error
    # A truncated or half-written snapshot is a distinct failure from a missing one:
    # the app is alive but its writer lost the race, which a retry can fix.
    raise ToolError.new(
      ToolErrorCodes::STATE_UNREADABLE,
      "MuseTerm tool state is not valid JSON: #{error.message}",
      "path" => STATE
    )
  end

  age = state_age_seconds
  raise ToolError.new(
    ToolErrorCodes::STATE_STALE,
    "MuseTerm has not refreshed tool state for #{age.to_i} seconds. The app may have quit or stopped responding.",
    "stateAgeSeconds" => age.to_i
  ) if age && age > TOOL_STATE_STALE_SECONDS

  redact_tool_payload(state)
end

TAB_UUID_PATTERN = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i
TAB_SHORT_ID_PATTERN = /\A#?[0-9a-hjkmnp-z]{4}\z/i

def normalized_tab_short_id(value)
  return nil unless value.is_a?(String)
  cleaned = value.strip.downcase
  return nil unless cleaned.match?(TAB_SHORT_ID_PATTERN)
  cleaned.start_with?("#") ? cleaned[1..] : cleaned
end

def resolve_tab_uuid_by_short_id(short_id, state = nil)
  return nil unless short_id
  current_state = state || (File.file?(STATE) ? read_state : nil)
  return nil unless current_state.is_a?(Hash)
  matches = current_state.fetch("tabs", []).select { |tab| tab["shortID"].to_s.downcase == short_id }
  return matches[0]["id"] if matches.length == 1 && matches[0]["id"].is_a?(String)
  nil
end

def resolve_explicit_tab_uuid(value, state = nil)
  raise "Use an explicit tab UUID or 4-char shortID from list_tabs." unless value.is_a?(String)
  cleaned = value.strip
  return cleaned if cleaned.match?(TAB_UUID_PATTERN)
  if (short_id = normalized_tab_short_id(cleaned))
    resolved = resolve_tab_uuid_by_short_id(short_id, state)
    return resolved if resolved
  end
  raise "Use an explicit tab UUID or 4-char shortID from list_tabs."
end

def selected_tab(state, selector)
  tabs = state.fetch("tabs", [])
  selector = "selected" if selector.nil? || selector.empty?
  return tabs.find { |tab| tab["isSelected"] } || tabs.first if selector == "selected"

  downcased = selector.strip.downcase
  if (exact = tabs.find { |tab| tab["id"].to_s.downcase == downcased })
    return exact
  end

  if (short_id = normalized_tab_short_id(selector))
    matches = tabs.select { |tab| tab["shortID"].to_s.downcase == short_id }
    return matches[0] if matches.length == 1
  end

  if selector =~ /\A\d+\z/
    index = selector.to_i
    return tabs.find { |tab| tab["index"] == index }
  end

  tabs.find { |tab|
    tab_id = tab["id"].to_s.downcase
    tab_id.start_with?(downcased) ||
      tab["title"] == selector
  }
end

def tail_chars(value, count)
  text = value.to_s
  return text if count.nil?
  limit = count.to_i
  return "" if limit <= 0
  chars = text.each_char.to_a
  chars.last(limit).join
end

def parse_common(args)
  tab = nil
  chars = nil
  json = false
  timeout = nil
  query = nil
  rest = []
  until args.empty?
    item = args.shift
    case item
    when "--tab", "-t"
      tab = args.shift
    when "--chars", "-c"
      chars = args.shift
    when "--query", "-q"
      query = args.shift
    when "--timeout"
      timeout = args.shift
    when "--json"
      json = true
    else
      rest << item
    end
  end
  [tab, chars, json, rest, timeout, query]
end

def print_json(value)
  puts JSON.pretty_generate(redact_tool_payload(value))
end

def text_payload(state, tab, field, chars)
  text = tab[field].to_s
  limit = chars.nil? ? nil : chars.to_i
  returned = tail_chars(text, chars)
  {
    "schemaVersion" => state["schemaVersion"],
    "app" => state["app"],
    "version" => state["version"],
    "snapshotSequence" => state["snapshotSequence"],
    "tabID" => tab["id"],
    "shellName" => tab["shellName"],
    "currentDirectory" => tab["currentDirectory"],
    "selectedTabID" => state["selectedTabID"],
    "field" => field,
    "text" => returned,
    "textCharacters" => text.length,
    "returnedCharacters" => returned.length,
    "limit" => limit,
    "truncated" => limit ? text.length > limit : false
  }
end

def tab_summary_keys
  ["id", "shortID", "index", "title", "subtitle", "currentDirectory", "shellName", "sessionTunnelStatus", "aiControlled", "aiLeaseID", "aiLeaseExpiresAt", "aiRequiresTakeover", "aiLastLeaseReleaseReason", "aiHumanIntervened", "agent", "runtime", "isSelected", "state", "columns", "rows", "updatedAt"]
end

def tab_summaries(state)
  state.fetch("tabs", []).map { |tab|
    tab.slice(*tab_summary_keys)
  }
end

def tabs_payload(state)
  {
    "schemaVersion" => state["schemaVersion"],
    "app" => state["app"],
    "version" => state["version"],
    "snapshotSequence" => state["snapshotSequence"],
    "selectedTabID" => state["selectedTabID"],
    "eventCursor" => state["eventCursor"],
    "sessions" => state["sessions"],
    "tabs" => tab_summaries(state)
  }
end

def session_tunnels_payload(state)
  tunnels = state.fetch("tabs", []).each_with_object([]) { |tab, out|
    tunnel = tab["sessionTunnelStatus"]
    next unless tunnel
    out << tunnel.merge(
      "tabID" => tab["id"],
      "tabIndex" => tab["index"],
      "tabTitle" => tab["title"],
      "tabShellName" => tab["shellName"]
    )
  }
  {
    "schemaVersion" => state["schemaVersion"],
    "app" => state["app"],
    "version" => state["version"],
    "snapshotSequence" => state["snapshotSequence"],
    "selectedTabID" => state["selectedTabID"],
    "sessionTunnels" => tunnels
  }
end

EXPIRING_TOOL_ACTIONS = %w[input send_text send_key send_mouse takeover_tab renew_tab_control resume_tab_control release_tab submit_playbook_draft].freeze
NO_AUTH_TOOL_ACTIONS = %w[report_agent_state wait_session list_attention get_agent_state read_session_events].freeze

def access_denied_response?(response)
  return false unless response.is_a?(Hash) && response["ok"] == false
  err = response["error"].to_s
  err == "secret_access_denied" ||
    err == "invalid_capability" ||
    err.downcase.include?("not paired") ||
    err.include?("尚未配对")
end

def send_request(action:, tab: nil, chars: nil, text: nil, key: nil, bytes: nil, submit: nil, idempotency_key: nil, lease_id: nil, column: nil, row: nil, button: nil, directory: nil, profile: nil, shortcut: nil, steps: nil, replace: nil, requires_user_authentication: nil, allows_automation_playback: nil, tunnel_name: nil, target_host: nil, target_port: nil, local_port: nil, timeout_seconds: 3.0, agent_kind: nil, agent_report: nil, event_cursor: nil, event_limit: nil, wait_spec: nil, attention_id: nil, attention_version: nil, project_request: nil, playbook_request: nil, preview_request: nil, secret_name: nil, secret_purpose: nil, secret_query: nil, secret_command: nil, secret_slot_encodings: nil, profile_id: nil, operation_arguments: nil, secret_bindings: nil, capture_request: nil, plugin: nil, allow_auth_refresh: true)
  received = false
  timeout_seconds = timeout_seconds.to_f
  raise "timeout must be positive." if timeout_seconds <= 0

  ensure_dirs
  id = SecureRandom.uuid
  env_token = environment_mcp_token
  no_auth_action = NO_AUTH_TOOL_ACTIONS.include?(action) ||
    (!MOBILE_CONTROL_ONLY && action == "read_history") ||
    (action == "project_layout" && project_request && project_request["operation"] == "list")
  used_keychain_token = (!MOBILE_CONTROL_ONLY && env_token.nil? && !no_auth_action)
  resolved_auth_token = env_token || (no_auth_action ? nil : access_token)
  request = {
    "id" => id,
    "action" => action,
    "tab" => tab,
    "chars" => chars,
    "text" => text,
    "key" => key,
    "bytes" => bytes,
    "submit" => submit,
    "idempotencyKey" => idempotency_key,
    "leaseID" => lease_id,
    "column" => column,
    "row" => row,
    "button" => button,
    "directory" => directory,
    "profile" => profile,
    "shortcut" => shortcut,
    "steps" => steps,
    "replace" => replace,
    "requiresUserAuthentication" => requires_user_authentication,
    "allowsAutomationPlayback" => allows_automation_playback,
    "tunnelName" => tunnel_name,
    "targetHost" => target_host,
    "targetPort" => target_port,
    "localPort" => local_port,
    "clientID" => (env_token ? nil : CLIENT_ID),
    "controlID" => CONTROL_ID,
    "authToken" => resolved_auth_token,
    "projectRequest" => project_request,
    "playbookRequest" => playbook_request,
    "previewRequest" => preview_request,
    "secretName" => secret_name,
    "secretPurpose" => secret_purpose,
    "secretQuery" => secret_query,
    "secretCommand" => secret_command,
    "secretSlotEncodings" => secret_slot_encodings,
    "profileID" => profile_id,
    "operationArguments" => operation_arguments,
    "secretBindings" => secret_bindings,
    "captureRequest" => capture_request,
    "plugin" => plugin,
    "secretExpiresAt" => (Time.now.to_f + timeout_seconds if ["secret_generate", "secret_request", "secret_run_in_tab"].include?(action) || (["input", "send_text"].include?(action) && text.is_a?(String) && text.include?("${SECRET:"))),
    "expiresAt" => (Time.now.to_f + timeout_seconds if EXPIRING_TOOL_ACTIONS.include?(action)),
    "waitSpec" => wait_spec, "attentionID" => attention_id, "attentionVersion" => attention_version,
    "agentKind" => agent_kind, "agentReport" => agent_report,
    "eventCursor" => event_cursor, "eventLimit" => event_limit
  }.compact
  request_path = File.join(REQUESTS, "#{id}.json")
  private_tool_request(request_path, request)
  response_path = File.join(RESPONSES, "#{id}.json")
  last_runtime_check = 0

  response = Timeout.timeout(timeout_seconds) do
    loop do
      if File.file?(response_path)
        parsed = redact_tool_payload(JSON.parse(File.read(response_path)))
        FileUtils.rm_f(response_path)
        received = true
        break parsed
      end
      if action == "wait_session" && Process.clock_gettime(Process::CLOCK_MONOTONIC) - last_runtime_check >= 0.25
        last_runtime_check = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        runtime_result = wait_runtime_result(id, wait_spec)
        if runtime_result
          received = true
          FileUtils.rm_f(request_path)
          FileUtils.rm_f(response_path)
          break runtime_result
        end
      end
      sleep 0.05
    end
  end
  if allow_auth_refresh && used_keychain_token && resolved_auth_token && access_denied_response?(response)
    refreshed_token = access_token(force_refresh: true)
    if refreshed_token && refreshed_token != resolved_auth_token
      return send_request(
        action: action, tab: tab, text: text, key: key, bytes: bytes,
        submit: submit, idempotency_key: idempotency_key, column: column, row: row, button: button,
        directory: directory, profile: profile, shortcut: shortcut, steps: steps, replace: replace,
        requires_user_authentication: requires_user_authentication,
        allows_automation_playback: allows_automation_playback,
        tunnel_name: tunnel_name, target_host: target_host, target_port: target_port, local_port: local_port,
        timeout_seconds: timeout_seconds, agent_kind: agent_kind, agent_report: agent_report,
        event_cursor: event_cursor, event_limit: event_limit, wait_spec: wait_spec,
        attention_id: attention_id, attention_version: attention_version,
        project_request: project_request, playbook_request: playbook_request, preview_request: preview_request,
        secret_name: secret_name, profile_id: profile_id,
        operation_arguments: operation_arguments, secret_bindings: secret_bindings,
        capture_request: capture_request, plugin: plugin, allow_auth_refresh: false
      )
    end
  end
  response
rescue Timeout::Error
  raise ToolError.new(
    ToolErrorCodes::APP_NOT_RESPONDING,
    "MuseTerm did not answer the tool request in time.",
    "action" => action,
    "timeoutSeconds" => timeout_seconds
  )
ensure
  if (EXPIRING_TOOL_ACTIONS + ["project_layout", "secret_generate", "secret_request", "secret_run_in_tab"]).include?(action) && !received
    FileUtils.rm_f(request_path) if request_path
    FileUtils.rm_f(response_path) if response_path
  end
  if action == "wait_session" && id && !received
    abandon_wait(id)
    FileUtils.rm_f(request_path) if request_path
    FileUtils.rm_f(response_path) if response_path
  end
end

def require_tab(state, selector)
  tab = selected_tab(state, selector)
  return tab if tab

  # Distinguish "you named a tab that is gone" from "you named a tab that never existed":
  # an agent that just switched tabs needs the current list, not a blind retry.
  known = (state["tabs"] || []).map { |item| item["id"] }.compact
  raise ToolError.new(
    ToolErrorCodes::TAB_NOT_FOUND,
    "No MuseTerm tab matched #{selector.inspect}.",
    "selector" => selector.to_s,
    "availableTabIDs" => known
  )
end

def check_empty_screen_error!(tab, selector)
  raise "screen_unavailable: tab no longer exists (#{selector})." unless tab
  runtime = tab["runtime"]
  return unless runtime.is_a?(Hash)
  error_code = runtime["errorCode"].to_s.strip
  if runtime["connected"] == false || !error_code.empty?
    code = error_code.empty? ? "disconnected" : error_code
    raise "screen_unavailable: terminal runtime is disconnected (error=#{code})."
  end
end

def command_tabs(args)
  state = read_state
  print_json(tabs_payload(state))
end

def command_screen(args)
  tab_selector, chars, json, _rest = parse_common(args)
  state = read_state
  tab = require_tab(state, tab_selector)
  if json
    print_json(text_payload(state, tab, "screen", chars))
  else
    puts tail_chars(tab["screen"], chars)
  end
end

def command_plugin(args)
  subcommand = args.shift
  unless subcommand == "screen"
    raise "Usage: museterm plugin screen --plugin PACKAGE [--tab selected|INDEX|ID] [--timeout SECONDS]"
  end
  tab_selector = nil
  plugin = nil
  timeout = 8.0
  until args.empty?
    item = args.shift
    case item
    when "--tab", "-t"
      tab_selector = args.shift
    when "--plugin"
      plugin = args.shift
    when "--timeout"
      timeout = args.shift.to_f
    else
      raise "Unknown plugin screen option: #{item}"
    end
  end
  raise "Use --plugin <package id>." if plugin.nil? || plugin.empty?
  state = read_state
  tab = require_tab(state, tab_selector)
  response = send_request(action: "plugin_screen_test", tab: tab["id"], plugin: plugin,
                          timeout_seconds: timeout)
  print_json(response)
end

def resolve_tab_history(state, tab, chars = nil)
  history = tab["history"].to_s
  if history.empty? && Array(state["capabilities"]).include?("on-demand-history-v1")
    requested_chars = chars && chars.to_i > 0 ? chars.to_i : nil
    response = send_request(action: "read_history", tab: tab["id"], chars: requested_chars, timeout_seconds: 3.0)
    raise(response["error"] || "request failed") unless response["ok"]
    history = response["message"].to_s
  end
  history
end

def command_history(args)
  tab_selector, chars, json, _rest = parse_common(args)
  state = read_state
  tab = require_tab(state, tab_selector)
  if json
    resolved = tab.merge("history" => resolve_tab_history(state, tab, nil))
    print_json(text_payload(state, resolved, "history", chars))
  else
    puts tail_chars(resolve_tab_history(state, tab, chars), chars)
  end
end

def command_commands(args)
  tab_selector, chars, _json, _rest, _timeout, query = parse_common(args)
  state = read_state
  tab = require_tab(state, tab_selector)
  print_json(commands_payload(state, tab, chars, query))
end

def normalize_query_value(value)
  value.to_s.downcase.tr("-", "_")
end

def normalize_query_field(key, value)
  normalized = normalize_query_value(value)
  return nil if normalized.empty?

  case key
  when "risk", "risk_level"
    case normalized
    when "read_only", "readonly", "read" then ["risk", "read_only"]
    when "mutating", "mutation", "write" then ["risk", "mutating"]
    when "dangerous", "danger", "destructive" then ["risk", "dangerous"]
    when "unknown", "unclear" then ["risk", "unknown"]
    end
  when "state", "lifecycle", "lifecycle_state"
    case normalized
    when "running" then ["lifecycle", "running"]
    when "succeeded", "success", "ok" then ["lifecycle", "succeeded"]
    when "failed", "failure", "error" then ["lifecycle", "failed"]
    when "interrupted", "interrupt" then ["lifecycle", "interrupted"]
    when "superseded" then ["lifecycle", "superseded"]
    when "completed_unknown_status", "unknown" then ["lifecycle", "completed_unknown_status"]
    end
  when "boundary", "boundary_confidence"
    case normalized
    when "high" then ["boundary", "high"]
    when "medium", "med" then ["boundary", "medium"]
    when "low" then ["boundary", "low"]
    end
  end
end

def parse_command_query(query)
  filters = { "risk" => [], "lifecycle" => [], "boundary" => [], "text" => [] }
  query.to_s.split(/\s+/).each do |token|
    next if token.empty?
    key, raw_value = token.split(":", 2)
    if raw_value && !raw_value.empty?
      normalized = normalize_query_field(key.downcase, raw_value)
      if normalized
        filters[normalized[0]] << normalized[1]
        next
      end
    end
    filters["text"] << token
  end
  filters
end

def command_block_searchable_text(block)
  [
    block["command"],
    block["workingDirectory"],
    block["outputTail"],
    block["outputSummary"],
    block["statusText"],
    block["commandLifecycleState"],
    block["commandRiskLevel"],
    Array(block["commandRiskReasons"]).join(" "),
    block["commandStartSource"],
    block["completionSource"],
    block["commandBoundaryConfidence"],
    Array(block["commandBoundaryReasons"]).join(" ")
  ].compact.join("\n").downcase
end

def command_block_matches_query?(block, filters)
  unless filters["risk"].empty?
    return false unless filters["risk"].include?(block["commandRiskLevel"].to_s)
  end
  unless filters["lifecycle"].empty?
    return false unless filters["lifecycle"].include?(block["commandLifecycleState"].to_s)
  end
  unless filters["boundary"].empty?
    return false unless filters["boundary"].include?(block["commandBoundaryConfidence"].to_s)
  end
  return true if filters["text"].empty?

  searchable = command_block_searchable_text(block)
  filters["text"].all? { |term| searchable.include?(term.downcase) }
end

def filter_command_blocks(blocks, filters)
  return blocks if filters.nil?
  blocks.select { |block| command_block_matches_query?(block, filters) }
end

def command_query_filters(query)
  return nil if query.nil? || query.to_s.strip.empty?
  parse_command_query(query)
end

def commands_payload(state, tab, chars, query = nil)
  source_blocks = tab.fetch("commandBlocks", [])
  query_filters = command_query_filters(query)
  filtered_blocks = filter_command_blocks(source_blocks, query_filters)
  output_tail_limit = chars.nil? ? nil : chars.to_i
  blocks = filtered_blocks.map { |block|
    copy = block.dup
    output_tail = copy["outputTail"].to_s
    output_character_count = copy.key?("outputCharacterCount") ? copy["outputCharacterCount"].to_i : output_tail.length
    returned_tail = tail_chars(output_tail, chars)
    copy["outputTailCharacters"] = output_tail.length
    copy["outputTailReturnedCharacters"] = returned_tail.length
    copy["outputTailLimit"] = output_tail_limit
    copy["outputTailTruncated"] = output_tail_limit ? output_tail.length > output_tail_limit : false
    copy["outputTailStoredTruncated"] = output_character_count > output_tail.length
    copy["outputTail"] = returned_tail
    copy
  }
  {
    "schemaVersion" => state["schemaVersion"],
    "app" => state["app"],
    "version" => state["version"],
    "snapshotSequence" => state["snapshotSequence"],
    "tabID" => tab["id"],
    "shellName" => tab["shellName"],
    "currentDirectory" => tab["currentDirectory"],
    "selectedTabID" => state["selectedTabID"],
    "commandCount" => source_blocks.length,
    "filteredCommandCount" => filtered_blocks.length,
    "returnedCommandCount" => blocks.length,
    "commandQuery" => (query.nil? || query.to_s.strip.empty? ? nil : query.to_s),
    "commandQueryFilters" => query_filters,
    "outputTailLimit" => output_tail_limit,
    "diagnostics" => tab.fetch("commandDiagnostics", {}),
    "commands" => blocks
  }
end

def command_input(args)
  tab_selector, _chars, json, rest, timeout = parse_common(args)
  text = rest.join(" ")
  raise "input requires text." if text.empty?
  response = send_request(action: "input", tab: tab_selector, text: text, timeout_seconds: timeout || 3.0)
  if json
    print_json(response)
    return
  end
  response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
end

def command_key(args)
  tab_selector, _chars, json, rest, timeout = parse_common(args)
  key = rest.first
  raise "key requires a key name, for example enter or ctrl-c." if key.nil? || key.empty?
  response = send_request(action: "send_key", tab: tab_selector, key: key, timeout_seconds: timeout || 3.0)
  if json
    print_json(response)
    return
  end
  response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
end

def command_create_tab(args)
  _tab_selector, _chars, json, rest, timeout = parse_common(args)
  directory = rest.join(" ")
  response = send_request(
    action: "create_tab",
    directory: directory.empty? ? nil : directory,
    timeout_seconds: timeout || 3.0
  )
  if json
    print_json(response)
    return
  end
  response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
end

def command_ssh_profile(args)
  _tab_selector, _chars, json, rest, timeout = parse_common(args)
  profile = rest.join(" ")
  raise "ssh requires a saved SSH profile name." if profile.empty?
  response = send_request(action: "open_ssh_profile", profile: profile, timeout_seconds: timeout || 3.0)
  if json
    print_json(response)
    return
  end
  response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
end

def command_shortcuts(args)
  _tab_selector, _chars, json, _rest, timeout = parse_common(args)
  response = send_request(action: "list_shortcuts", timeout_seconds: timeout || 3.0)
  unless response["ok"]
    abort(response["error"] || "request failed")
  end
  if json
    print_json(response)
    return
  end
  response.fetch("shortcuts", []).each do |shortcut|
    marker = shortcut["canPlay"] ? "playable" : "blocked"
    flags = []
    flags << "touch-id" if shortcut["requiresUserAuthentication"]
    flags << "ai-off" unless shortcut.fetch("allowsAutomationPlayback", true)
    suffix = flags.empty? ? "" : "\t#{flags.join(",")}"
    puts "#{shortcut["title"]}\t#{shortcut["id"]}\t#{marker}#{suffix}"
  end
end

def command_shortcut(args)
  if args.first == "save"
    command_shortcut_save(args.drop(1).to_a)
    return
  end
  tab_selector, _chars, json, rest, timeout = parse_common(args)
  shortcut = rest.join(" ")
  raise "shortcut requires a recorded shortcut title." if shortcut.empty?
  response = send_request(
    action: "play_shortcut",
    tab: tab_selector,
    shortcut: shortcut,
    timeout_seconds: timeout || 3.0
  )
  if json
    print_json(response)
    return
  end
  response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
end

def command_shortcut_save(args)
  title = nil
  replace = nil
  steps = []
  send_return = true
  touch_id = nil
  automation = nil
  timeout = nil
  json = false
  index = 0
  while index < args.length
    arg = args[index]
    case arg
    when "--title"
      index += 1
      title = args[index]
      raise "--title needs a value." if title.nil?
    when "--replace"
      index += 1
      replace = args[index]
      raise "--replace needs a value." if replace.nil?
    when "--step"
      index += 1
      text = args[index]
      raise "--step needs a value." if text.nil?
      steps << text
    when "--no-return"
      send_return = false
    when "--touch-id"
      touch_id = true
    when "--no-automation"
      automation = false
    when "--timeout"
      index += 1
      timeout = args[index]
      raise "--timeout needs a value." if timeout.nil?
    when "--json"
      json = true
    else
      raise "Unknown shortcut save option: #{arg}"
    end
    index += 1
  end
  raise "shortcut save requires --title." if title.to_s.strip.empty?
  raise "shortcut save requires at least one --step." if steps.empty?
  response = send_request(
    action: "save_shortcut",
    shortcut: title,
    steps: steps.map { |text| { "text" => text, "sendReturn" => send_return } },
    replace: replace,
    requires_user_authentication: touch_id,
    allows_automation_playback: automation,
    timeout_seconds: timeout || 3.0
  )
  if json
    print_json(response)
    return
  end
  response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
end

def command_tunnels(args)
  _tab_selector, _chars, _json, _rest, _timeout = parse_common(args)
  print_json(session_tunnels_payload(read_state))
end

def session_tunnel_presets_payload(state)
  {
    "schemaVersion" => state["schemaVersion"],
    "snapshotSequence" => state["snapshotSequence"],
    "app" => state["app"],
    "version" => state["version"],
    "sessionTunnelPresets" => state.fetch("sessionTunnelPresets", [])
  }
end

def resolve_session_tunnel_preset(state, selector)
  value = selector.to_s.strip
  return nil if value.empty?
  presets = state.fetch("sessionTunnelPresets", [])
  presets.find { |preset| preset["id"] == value } ||
    presets.find { |preset| preset["id"].to_s.start_with?(value) } ||
    presets.find { |preset| preset["name"] == value } ||
    presets.find { |preset| preset["name"].to_s.casecmp?(value) }
end

def command_tunnel(args)
  tab_selector, _chars, json, rest, timeout = parse_common(args)
  subcommand = rest.shift
  case subcommand
  when "start"
    target_host = nil
    target_port = nil
    local_port = nil
    tunnel_name = nil
    until rest.empty?
      item = rest.shift
      case item
      when "--target-host"
        target_host = rest.shift
      when "--target-port"
        target_port = rest.shift&.to_i
      when "--local-port"
        local_port = rest.shift&.to_i
      when "--name"
        tunnel_name = rest.shift
      else
        raise "unknown tunnel start option: #{item}"
      end
    end
    raise "tunnel start requires --target-host." if target_host.to_s.empty?
    raise "tunnel start requires --target-port." if target_port.nil? || target_port <= 0
    raise "tunnel start requires --local-port." if local_port.nil? || local_port <= 0
    response = send_request(
      action: "start_session_tunnel",
      tab: tab_selector,
      tunnel_name: tunnel_name,
      target_host: target_host,
      target_port: target_port,
      local_port: local_port,
      timeout_seconds: timeout || 3.0
    )
    if json
      print_json(response)
      return
    end
    response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
  when "stop"
    response = send_request(
      action: "stop_session_tunnel",
      tab: tab_selector,
      timeout_seconds: timeout || 3.0
    )
    if json
      print_json(response)
      return
    end
    response["ok"] ? puts(response["message"] || "ok") : abort(response["error"] || "request failed")
  when "list", nil
    command_tunnels(args)
  when "presets", "history"
    print_json(session_tunnel_presets_payload(read_state))
  else
    raise "unknown tunnel subcommand: #{subcommand}"
  end
end

class Hash
  def slice(*keys)
    keys.each_with_object({}) { |key, out| out[key] = self[key] if key?(key) }
  end
end

# The MCP stdio transport delimits messages with newlines, but LSP-style Content-Length
# framing is common enough that we accept either and answer in whichever the client opened with.
MCP_FRAMING = { mode: nil }

def read_mcp_message
  while (line = STDIN.gets)
    line = line.strip
    next if line.empty?

    if line.start_with?("{")
      MCP_FRAMING[:mode] ||= :ndjson
      return JSON.parse(line)
    end

    headers = {}
    key, value = line.split(":", 2)
    headers[key.downcase] = value.strip if key && value
    while (header = STDIN.gets)
      header = header.strip
      break if header.empty?
      key, value = header.split(":", 2)
      headers[key.downcase] = value.strip if key && value
    end
    length = headers["content-length"].to_i
    return nil if length <= 0
    body = STDIN.read(length)
    return nil if body.nil?
    MCP_FRAMING[:mode] ||= :content_length
    return JSON.parse(body.force_encoding(Encoding::UTF_8))
  end
  nil
end

def write_mcp_message(payload)
  MCP_WRITE_LOCK.synchronize do
  body = JSON.generate(payload)
  if MCP_FRAMING[:mode] == :content_length
    STDOUT.write("Content-Length: #{body.bytesize}\r\n\r\n#{body}")
  else
    STDOUT.write("#{body}\n")
  end
  STDOUT.flush
  end
end

def tool_result_text(text)
  { "content" => [{ "type" => "text", "text" => redact_tool_result_text(text.to_s) }] }
end

def mcp_tools
  [
    *agent_mcp_tools,
    *wait_mcp_tools,
    *project_mcp_tools,
    *preview_mcp_tools,
    *secret_mcp_tools,
    {
      "name" => "help",
      "description" => "Read MuseTerm collaboration instructions first: takeover, background input, renewal, unlock, archives and release.",
      "inputSchema" => { "type" => "object", "properties" => {} }
    },
    *["takeover_tab", "renew_tab_control", "release_tab"].map { |name|
      {
        "name" => name,
        "description" => "#{name}: use a tab UUID from list_tabs. Takeover locks human input for a renewable 120-second lease. Read help first; release when finished.",
        "inputSchema" => {
          "type" => "object", "required" => ["tab"],
          "properties" => { "tab" => { "type" => "string" }, "timeout" => { "type" => "number" } }
        }
      }
    },
    {
      "name" => "resume_tab_control",
      "description" => "Atomically resume a naturally expired (lease_expired) 120-second lease for the exact same MCP connection without sending any terminal bytes. Rejected if a human unlocked or typed in the tab, if another owner took control, if the lease was explicitly released, or if the process/context changed.",
      "inputSchema" => {
        "type" => "object", "required" => ["tab"],
        "properties" => {
          "tab" => { "type" => "string", "description" => "Explicit tab UUID from list_tabs." },
          "lease_id" => { "type" => "string", "description" => "Optional previous lease UUID returned by takeover_tab to pin continuity." },
          "timeout" => { "type" => "number" }
        }
      }
    },
    {
      "name" => "list_tabs",
      "description" => "List MuseTerm tabs and their ids, titles, selection state, size, working directory, and detected shell name.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "metadata" => { "type" => "boolean", "description" => "return schema/version metadata with tabs" }
        }
      }
    },
    {
      "name" => "read_screen",
      "description" => "Read the latest visible screen from a MuseTerm tab.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "tab" => { "type" => "string", "description" => "selected, 1-based index, id prefix, or title" },
          "chars" => { "type" => "integer", "description" => "maximum tail characters" },
          "metadata" => { "type" => "boolean", "description" => "return JSON with truncation metadata" }
        }
      }
    },
    {
      "name" => "read_history",
      "description" => "Read terminal scrollback/history from a MuseTerm tab.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "tab" => { "type" => "string" },
          "chars" => { "type" => "integer" },
          "metadata" => { "type" => "boolean", "description" => "return JSON with truncation metadata" }
        }
      }
    },
    {
      "name" => "read_commands",
      "description" => "Read recent structured command blocks from a MuseTerm tab. Query supports risk:, lifecycle:/state:, boundary:, and text terms.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "tab" => { "type" => "string" },
          "chars" => { "type" => "integer", "description" => "maximum tail characters per command output" },
          "query" => { "type" => "string", "description" => "filter command blocks, for example risk:dangerous lifecycle:failed rm" }
        }
      }
    },
    {
      "name" => "create_tab",
      "description" => "Create a new local MuseTerm tab, optionally starting in an existing directory.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "directory" => { "type" => "string", "description" => "optional start directory" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    },
    {
      "name" => "open_ssh_profile",
      "description" => "Open a saved MuseTerm SSH profile in a new tab by display name.",
      "inputSchema" => {
        "type" => "object",
        "required" => ["profile"],
        "properties" => {
          "profile" => { "type" => "string", "description" => "saved SSH profile display name" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    },
    {
      "name" => "list_session_tunnels",
      "description" => "List active or recently failed MuseTerm session tunnels with local and remote endpoints.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {}
      }
    },
    {
      "name" => "start_session_tunnel",
      "description" => "Start a MuseTerm session tunnel through a tab that is already logged into the deepest reachable server. Supply preset with a saved preset id/name, or supply targetHost, targetPort, and localPort. The local listener binds to 127.0.0.1 only.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "tab" => { "type" => "string", "description" => "selected, 1-based index, id prefix, or title" },
          "preset" => { "type" => "string", "description" => "saved preset id, id prefix, or exact name" },
          "name" => { "type" => "string", "description" => "optional tunnel display name" },
          "targetHost" => { "type" => "string", "description" => "host reachable from the deepest logged-in server" },
          "targetPort" => { "type" => "integer", "description" => "remote target TCP port" },
          "localPort" => { "type" => "integer", "description" => "local 127.0.0.1 listener port on this Mac" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to accept the request" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    },
    {
      "name" => "list_session_tunnel_presets",
      "description" => "List recently used MuseTerm session tunnel presets, including id, name, target host/port, local port, last-used time, and use count.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {}
      }
    },
    {
      "name" => "stop_session_tunnel",
      "description" => "Stop the session tunnel occupying a MuseTerm tab.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "tab" => { "type" => "string", "description" => "selected, 1-based index, id prefix, or title" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to accept the request" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    },
    {
      "name" => "\#(PlaybookDraftTool.action)",
      "description" => "\#(PlaybookDraftTool.description)",
      "inputSchema" => JSON.parse(%q!\#(PlaybookDraftTool.inputSchema)!)
    },
    {
      "name" => "list_shortcuts",
      "description" => "List recorded MuseTerm terminal shortcuts with ids, titles, event counts, durations, whether each can be replayed through MCP, whether replay requires the user's Touch ID, and whether AI replay is allowed.",
      "inputSchema" => {
        "type" => "object",
        "properties" => {
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" }
        }
      }
    },
    {
      "name" => "save_shortcut",
      "description" => "Create or replace a MuseTerm terminal shortcut from plain text steps. Each step is sent as typed, with a return appended unless sendReturn is false. Cannot store passwords or echo-off input, and refuses to replace a shortcut that already contains protected input. Requires paired tool write access.",
      "inputSchema" => {
        "type" => "object",
        "required" => ["shortcut", "steps"],
        "properties" => {
          "shortcut" => { "type" => "string", "description" => "title for the shortcut, up to 80 characters" },
          "replace" => { "type" => "string", "description" => "title of an existing shortcut to overwrite. Omit to create a new one." },
          "steps" => {
            "type" => "array",
            "maxItems" => 24,
            "description" => "ordered input steps, at most 24",
            "items" => {
              "type" => "object",
              "required" => ["text"],
              "properties" => {
                "text" => { "type" => "string", "description" => "characters to send, up to 4096 bytes" },
                "delayMilliseconds" => { "type" => "integer", "description" => "wait before this step, 0 to 300000. The first step never waits." },
                "sendReturn" => { "type" => "boolean", "description" => "append a return. Defaults to true." }
              }
            }
          },
          "requiresUserAuthentication" => { "type" => "boolean", "description" => "ask for Touch ID before every replay. Omit to keep the current value when replacing, or false when creating." },
          "allowsAutomationPlayback" => { "type" => "boolean", "description" => "allow MCP, CLI and AppleScript replay. Omit to keep the current value when replacing, or true when creating." },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" }
        }
      }
    },
    {
      "name" => "play_shortcut",
      "description" => "Replay a recorded MuseTerm terminal shortcut in a tab. Shortcuts containing protected echo-off input, and shortcuts the user marked as not playable by AI, are refused. A shortcut that requires Touch ID waits for the user at the Mac before it replays; cancelling or failing authentication refuses the replay.",
      "inputSchema" => {
        "type" => "object",
        "required" => ["shortcut"],
        "properties" => {
          "tab" => { "type" => "string", "description" => "selected, 1-based index, id prefix, or title" },
          "shortcut" => { "type" => "string", "description" => "recorded shortcut title" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer. Shortcuts that require Touch ID need enough time for the person at the Mac to authenticate." },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    },
    {
      "name" => "send_text",
      "description" => "Send text to a MuseTerm tab identified by explicit UUID. Set submit=true to atomically write text plus a single Enter (CR, normalizing any single trailing \\r\\n/\\n/\\r) in one PTY write instead of calling send_text followed by send_key(\"enter\"). Supports MuseTerm vault placeholders `${SECRET:<name>}` (and optional encoding `${SECRET:<name>:json}`, `:base64`, `:shell`): when included, MuseTerm resolves the named secret locally after one-click user approval (with optional per-tab session trust; outbound network commands like curl/nc always re-confirm), sends the real secret to the PTY, masks the terminal screen display back to `${SECRET:<name>}`, and dynamically redacts all future reads so AI never sees plaintext. On SSH tabs, atomic submit writes in a single PTY frame and fails immediately on PTY backpressure or SSH/context drop without buffering for delayed replay; multiline commands (such as heredocs) are sent as one atomic payload rather than split into multiple submissions (subject to the tab's multiline safety policy). Pass idempotency_key (1-128 printable ASCII chars) so retrying the same call returns deduplicated=true without writing duplicate input or Enter.",
      "inputSchema" => {
        "type" => "object",
        "required" => ["text"],
        "properties" => {
          "tab" => { "type" => "string", "description" => "explicit tab UUID from list_tabs" },
          "text" => { "type" => "string", "description" => "UTF-8 text to write to the terminal" },
          "submit" => { "type" => "boolean", "default" => false, "description" => "when true, atomically append a single Enter (CR) in the same PTY write so the command is submitted once" },
          "idempotency_key" => { "type" => "string", "description" => "optional retry key (1-128 printable ASCII chars) scoped to this MCP connection and tab; retrying the same payload returns deduplicated=true without duplicate PTY writes" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata (including submitted/deduplicated)" }
        }
      }
    },
    {
      "name" => "send_key",
      "description" => "Send a named control or navigation key such as ctrl-c, tab, escape, up, down, left, right, or standalone enter. Prefer send_text with submit=true for running shell commands atomically instead of separate send_text + send_key(\"enter\") calls.",
      "inputSchema" => {
        "type" => "object",
        "required" => ["key"],
        "properties" => {
          "tab" => { "type" => "string", "description" => "explicit tab UUID from list_tabs" },
          "key" => { "type" => "string", "description" => "named key such as enter, ctrl-c, tab, escape, up, down, left, right" },
          "idempotency_key" => { "type" => "string", "description" => "optional retry key (1-128 printable ASCII chars) scoped to this MCP connection and tab; retrying the same key returns deduplicated=true without sending it twice" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    },
    {
      "name" => "send_mouse",
      "description" => "Click a 1-based terminal cell in a controlled tab. Requires paired write access, a takeover_tab lease held by this MCP connection, and an online MuseTerm UI. The terminal program must have enabled mouse tracking and Settings > Behavior > Forward mouse reporting must be on. This sends a terminal mouse report; it does not move or click the macOS pointer.",
      "inputSchema" => {
        "type" => "object",
        "required" => ["tab", "column", "row"],
        "properties" => {
          "tab" => { "type" => "string", "description" => "explicit tab UUID previously returned by list_tabs and taken over in this MCP connection" },
          "column" => { "type" => "integer", "minimum" => 1, "description" => "1-based terminal cell column; the leftmost cell is 1" },
          "row" => { "type" => "integer", "minimum" => 1, "description" => "1-based terminal cell row; the top cell is 1" },
          "button" => { "type" => "string", "enum" => ["left", "middle", "right"], "default" => "left", "description" => "click button; defaults to left" },
          "timeout" => { "type" => "number", "description" => "seconds to wait for MuseTerm to answer" },
          "metadata" => { "type" => "boolean", "description" => "return JSON response metadata" }
        }
      }
    }
  ]
end

# Reject undeclared nested fields before file transport. The app validates content and limits.
def valid_playbook_shape?(value, schema)
  case schema.fetch("type")
  when "object"
    return false unless value.is_a?(Hash) && (schema.fetch("required", []) - value.keys).empty?
    fields = schema.fetch("properties", {})
    value.all? do |key, item|
      field = fields.fetch(key, schema["additionalProperties"])
      field.is_a?(Hash) && valid_playbook_shape?(item, field)
    end
  when "array" then value.is_a?(Array) && value.all? { |item| valid_playbook_shape?(item, schema.fetch("items")) }
  when "string" then value.is_a?(String)
  when "integer" then value.is_a?(Integer) || (value.is_a?(Float) && value.finite? && value == value.to_i)
  when "boolean" then value == true || value == false
  else false
  end
end

def call_tool(name, args)
  args ||= {}
  return tool_result_text(JSON.pretty_generate(preview_tool(args))) if name == "preview"
  return tool_result_text(JSON.pretty_generate(project_tool(args))) if name == "project_layout"
  return tool_result_text(JSON.pretty_generate(wait_tool(args))) if name == "wait_session"
  if ["list_attention", "acknowledge_attention"].include?(name)
    return tool_result_text(JSON.pretty_generate(attention_tool(name, args)))
  end
  if agent_mcp_tools.any? { |tool| tool["name"] == name }
    return tool_result_text(JSON.pretty_generate(agent_request(name, args)))
  end
  case name
  when "help"
    tool_result_text(JSON.pretty_generate({
      "version" => "\#(AppVersion.value)",
      "workflow" => [
        "Call list_tabs and read_screen/read_history/read_commands to inspect the target. Use its explicit UUID or 4-char shortID for every subsequent operation.",
        "Call takeover_tab(tab: UUID) before operating. Requires paired tool write access in MuseTerm Settings. Each MCP process has a separate owner identity; another process cannot write or release your lease.",
        "Call send_text, send_key or send_mouse with the same tab UUID. For running shell commands (especially on SSH tabs), prefer send_text(tab: UUID, text: cmd, submit: true, idempotency_key: key): it writes text + one Enter (CR) atomically in a single PTY write, avoids text/Enter split and duplicate retries, and fails fast if the SSH/PTY is stalled or disconnected. Use send_text(submit: false) only for typing without executing, and send_key for control/navigation keys (ctrl-c, tab, escape, arrows). send_mouse clicks a 1-based terminal cell only while the terminal program has mouse tracking enabled and MuseTerm's mouse-reporting preference is on; it does not move the macOS pointer. Input does not select the tab or bring MuseTerm forward.",
        "The lease expires after 120 seconds without successful input or renew_tab_control. For long commands, renew every 60 seconds while monitoring output. Reads do not renew. Never resend commands just to renew.",
        "Call release_tab in your cleanup/finally path. Normal MCP EOF also attempts release. Terminal exit, tab close and lease expiry release automatically.",
        "Human unlock immediately releases the lease (release_reason: human_unlock, human_intervened: true). Natural 120s timeout releases with release_reason: lease_expired and human_intervened: false. When a write or renew fails with release_reason == lease_expired, previous_owner_matches == true, human_intervened == false and can_auto_reacquire == true, you may call resume_tab_control(tab: UUID, lease_id: optional) to atomically re-acquire without sending PTY bytes. If human_intervened is true or resume_tab_control is denied, stop and coordinate with the human before calling takeover_tab.",
        "Read aiControlled, aiLeaseID, aiLeaseExpiresAt, aiRequiresTakeover, aiLastLeaseReleaseReason and aiHumanIntervened from list_tabs. After release or expiry, either resume_tab_control (only for uncontested natural expiry by the same connection) or explicit takeover_tab is required for further tool writes.",
        "Input archives are local JSONL, accessible from Settings > Tools > Open AI archives. Password-mode input is omitted and recognized secrets redacted. Avoid secrets in visible commands. Partial input is buffered until Enter, interrupt or release.",
        "Secrets & credentials workflow (NEVER pass plaintext secrets to send_text, NEVER ask the user to paste secrets into chat or manually run a command because of secret_plaintext_rejected): (1) Easiest path — embed `${SECRET:<name>}` directly in send_text (e.g. `echo 'mem0_key=${SECRET:mem0}' >> ~/.env`, optional `:json`/`:base64`/`:shell` encoding); call secret_list first if you need to check exact secret names, or secret_request(name, purpose) if the secret does not exist yet. MuseTerm prompts the user natively for one-click approval (with optional per-tab trust; outbound commands like curl/nc always re-confirm), injects the real value locally into the PTY, masks the terminal screen display back to `${SECRET:<name>}`, and dynamically redacts future reads. (2) Alternative explicit path — call secret_run_in_tab(tab: UUID, command: '...{{SLOT}}...', bindings: {SLOT: 'muse-secret-ref:<uuid>' or {reference, encoding: 'raw'|'json_string'|'base64'|'shell_single'}}).",
        "Use a separate tab for tool-driven shortcut playback, file transfer or session tunnels. Controlled tabs support send_text, send_key, send_mouse and secret_run_in_tab. Tool writes require paired write access, a lease owned by this MCP connection, and the MuseTerm UI online. Unlock does not interrupt a running shell command."
      ],
      "tools" => mcp_tools
    }))
  when "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab"
    tab = resolve_explicit_tab_uuid(args.fetch("tab"))
    lease_id = args["lease_id"] || args["leaseID"]
    response = send_request(action: name, tab: tab, lease_id: lease_id, timeout_seconds: args["timeout"] || 6.0)
    raise_control_response_error!(response) unless response["ok"]
    if name == "release_tab"
      CONTROLLED_TABS.delete_if { |id, _| id.downcase == tab.downcase }
    else
      CONTROLLED_TABS[tab.upcase] = true
    end
    tool_result_text(JSON.pretty_generate(response))
  when "list_tabs"
    state = read_state
    payload = args["metadata"] ? tabs_payload(state) : tab_summaries(state)
    tool_result_text(JSON.pretty_generate(payload))
  when "read_screen"
    state = read_state
    tab = require_tab(state, args["tab"])
    if args["metadata"]
      rendered = tail_chars(tab["screen"], args["chars"])
      if rendered.strip.empty?
        check_empty_screen_error!(tab, args["tab"])
      end
      tool_result_text(JSON.pretty_generate(text_payload(state, tab, "screen", args["chars"])))
    else
      rendered = tail_chars(tab["screen"], args["chars"])
      if rendered.strip.empty?
        sleep 0.15
        retried_state = read_state
        retried_tab = selected_tab(retried_state, args["tab"])
        check_empty_screen_error!(retried_tab, args["tab"])
        rendered = tail_chars(retried_tab["screen"], args["chars"])
        check_empty_screen_error!(retried_tab, args["tab"]) if rendered.strip.empty?
      end
      tool_result_text(rendered)
    end
  when "read_history"
    state = read_state
    tab = require_tab(state, args["tab"])
    if args["metadata"]
      resolved = tab.merge("history" => resolve_tab_history(state, tab, nil))
      tool_result_text(JSON.pretty_generate(text_payload(state, resolved, "history", args["chars"])))
    else
      tool_result_text(tail_chars(resolve_tab_history(state, tab, args["chars"]), args["chars"]))
    end
  when "read_commands"
    state = read_state
    tab = require_tab(state, args["tab"])
    tool_result_text(JSON.pretty_generate(commands_payload(state, tab, args["chars"], args["query"])))
  when "create_tab"
    response = send_request(
      action: "create_tab",
      directory: args["directory"],
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "open_ssh_profile"
    response = send_request(
      action: "open_ssh_profile",
      profile: args.fetch("profile"),
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "list_session_tunnels"
    state = read_state
    tool_result_text(JSON.pretty_generate(session_tunnels_payload(state)))
  when "list_session_tunnel_presets"
    state = read_state
    tool_result_text(JSON.pretty_generate(session_tunnel_presets_payload(state)))
  when "start_session_tunnel"
    preset = resolve_session_tunnel_preset(read_state, args["preset"])
    raise "Session tunnel preset not found: #{args["preset"]}" if args["preset"] && preset.nil?
    target_host = preset ? preset["targetHost"] : args["targetHost"]
    target_port = preset ? preset["targetPort"] : args["targetPort"]
    local_port = preset ? preset["localPort"] : args["localPort"]
    tunnel_name = args.key?("name") ? args["name"] : preset&.fetch("name", nil)
    raise "start_session_tunnel requires preset or targetHost." if target_host.to_s.empty?
    raise "start_session_tunnel requires preset or targetPort." if target_port.to_i <= 0
    raise "start_session_tunnel requires preset or localPort." if local_port.to_i <= 0
    response = send_request(
      action: "start_session_tunnel",
      tab: args["tab"],
      tunnel_name: tunnel_name,
      target_host: target_host,
      target_port: target_port.to_i,
      local_port: local_port.to_i,
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "stop_session_tunnel"
    response = send_request(
      action: "stop_session_tunnel",
      tab: args["tab"],
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "list_shortcuts"
    response = send_request(
      action: "list_shortcuts",
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(JSON.pretty_generate(response))
  when "submit_playbook_draft"
    raise "Expected a playbook object." unless args.is_a?(Hash)
    raise "Playbook too large." if JSON.generate(args).bytesize > \#(PlaybookDraft.maxBytes)
    schema = mcp_tools.find { |tool| tool["name"] == name }.fetch("inputSchema")
    raise "Invalid playbook fields." unless valid_playbook_shape?(args, schema)
    args.fetch("variables", {}).each do |key, value|
      raise "Invalid playbook variable." unless key.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
      raise "secret_plaintext_rejected" if key.match?(/\#(PlaybookDraftTool.sensitiveVariablePattern)/)
      assignment = "#{key}=#{value}"
      raise "secret_plaintext_rejected" unless redact_tool_text(assignment) == assignment
    end
    response = send_request(action: name, playbook_request: args, timeout_seconds: 10.0)
    raise(response["error"] || "playbook_draft_rejected") unless response["ok"]
    tool_result_text(JSON.generate(response.slice("action", "ok", "message")))
  when "save_shortcut"
    response = send_request(
      action: "save_shortcut",
      shortcut: args.fetch("shortcut"),
      steps: args.fetch("steps"),
      replace: args["replace"],
      requires_user_authentication: args["requiresUserAuthentication"],
      allows_automation_playback: args["allowsAutomationPlayback"],
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(JSON.pretty_generate(response))
  when "play_shortcut"
    response = send_request(
      action: "play_shortcut",
      tab: args["tab"],
      shortcut: args.fetch("shortcut"),
      timeout_seconds: args["timeout"] || 3.0
    )
    raise(response["error"] || "request failed") unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "secret_list"
    tool_result_text(JSON.pretty_generate(secret_list_tool(args)))
  when "secret_request"
    tool_result_text(JSON.generate(secret_request_tool(args)))
  when "secret_run_in_tab"
    tool_result_text(JSON.pretty_generate(secret_run_in_tab_tool(args)))
  when "secret_generate"
    tool_result_text(JSON.generate(secret_generate_tool(args)))
  when "secret_use"
    tool_result_text(JSON.generate(secret_use_tool(args)))
  when "secret_capture_kubernetes"
    tool_result_text(JSON.generate(secret_capture_tool(args)))
  when "send_text"
    raw_tab = args["tab"].to_s.strip
    if (short_id = normalized_tab_short_id(raw_tab))
      resolved = resolve_tab_uuid_by_short_id(short_id)
      tab = resolved if resolved
    end
    tab ||= raw_tab
    if tab.empty? || tab == "selected" || tab.match?(/\A\d+\z/)
      raise "Use an explicit tab UUID or 4-char shortID from list_tabs for send_text; positional tab indexes shift when tabs open, close, or detach."
    end
    submit = args["submit"]
    if !submit.nil? && submit != true && submit != false
      raise "send_text submit must be a boolean."
    end
    idempotency_key = args["idempotency_key"] || args["idempotencyKey"]
    if !idempotency_key.nil? && !idempotency_key.is_a?(String)
      raise "send_text idempotency_key must be a string."
    end
    text_payload = args.fetch("text")
    has_secret_placeholder = text_payload.is_a?(String) && text_payload.include?("${SECRET:")
    default_timeout = has_secret_placeholder ? 120.0 : 6.0
    response = send_request(
      action: "input",
      tab: tab,
      text: text_payload,
      submit: submit ? true : nil,
      idempotency_key: idempotency_key,
      timeout_seconds: args["timeout"] || default_timeout
    )
    raise_control_response_error!(response) unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "send_key"
    raw_tab = args["tab"].to_s.strip
    if (short_id = normalized_tab_short_id(raw_tab))
      resolved = resolve_tab_uuid_by_short_id(short_id)
      tab = resolved if resolved
    end
    tab ||= raw_tab
    if tab.empty? || tab == "selected" || tab.match?(/\A\d+\z/)
      raise "Use an explicit tab UUID or 4-char shortID from list_tabs for send_key; positional tab indexes shift when tabs open, close, or detach."
    end
    idempotency_key = args["idempotency_key"] || args["idempotencyKey"]
    if !idempotency_key.nil? && !idempotency_key.is_a?(String)
      raise "send_key idempotency_key must be a string."
    end
    response = send_request(
      action: "send_key",
      tab: tab,
      key: args.fetch("key"),
      idempotency_key: idempotency_key,
      timeout_seconds: args["timeout"] || 6.0
    )
    raise_control_response_error!(response) unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  when "send_mouse"
    tab = resolve_explicit_tab_uuid(args.fetch("tab"))
    raise "Call takeover_tab for this tab in the same MCP connection first." unless CONTROLLED_TABS.keys.any? { |id| id.downcase == tab.downcase }
    response = send_request(
      action: "send_mouse",
      tab: tab,
      column: args.fetch("column"),
      row: args.fetch("row"),
      button: args["button"] || "left",
      timeout_seconds: args["timeout"] || 6.0
    )
    raise_control_response_error!(response) unless response["ok"]
    tool_result_text(args["metadata"] ? JSON.pretty_generate(response) : (response["message"] || "ok"))
  else
    raise "Unknown tool: #{name}"
  end
end

\#(TerminalMCPDispatcher.script)

\#(TerminalAgentCLI.script)
\#(TerminalRuntimeCLI.script)
\#(TerminalWaitCLI.script)
\#(TerminalProjectCLI.script)
\#(TerminalPreviewCLI.script)
\#(TerminalSecretCLI.script)

def command_help
  puts <<~HELP
    MuseTerm CLI

    Commands:
      museterm --version
      museterm tabs
      museterm screen [--tab selected|INDEX|ID] [--chars N] [--json]
      museterm plugin screen --plugin PACKAGE [--tab selected|INDEX|ID] [--timeout SECONDS]
      museterm history [--tab selected|INDEX|ID] [--chars N] [--json]
      museterm commands [--tab selected|INDEX|ID] [--chars N] [--query QUERY]
      museterm input [--tab selected|INDEX|ID] [--timeout SECONDS] [--json] TEXT
      museterm key [--tab selected|INDEX|ID] [--timeout SECONDS] [--json] enter|ctrl-c|tab|escape|up|down|left|right
      museterm tab [--timeout SECONDS] [--json] [DIRECTORY]
      museterm ssh [--timeout SECONDS] [--json] PROFILE_NAME
      museterm tunnels
      museterm tunnel presets
      museterm tunnel start [--tab selected|INDEX|ID] [--timeout SECONDS] [--json] --target-host HOST --target-port PORT --local-port PORT [--name NAME]
      museterm tunnel stop [--tab selected|INDEX|ID] [--timeout SECONDS] [--json]
      museterm shortcuts [--timeout SECONDS] [--json]
      museterm shortcut [--tab selected|INDEX|ID] [--timeout SECONDS] [--json] SHORTCUT_TITLE
      museterm shortcut save --title TITLE [--replace OLD_TITLE] [--no-return] [--touch-id] [--no-automation] --step TEXT [--step TEXT ...]
      museterm secret generate NAME
      museterm mcp
      museterm attention [read --item UUID --version N] [--tab UUID]
      museterm wait SPEC_JSON
      museterm project OPERATION [REQUEST_JSON]
      museterm preview [--tab UUID] FILE_OR_--stdin_OR_--close
      museterm agent bind --tab UUID --kind claude|codex
      museterm agent report --binding PRIVATE_FILE --activity working|idle|blocked|unknown|exited [--block-reason approval|question|other] [--result completed|failed|interrupted|unknown]
      museterm agent status --tab UUID
      museterm agent events [--after CURSOR_JSON] [--limit N]

    MCP config example:
      {"mcpServers":{"museterm":{"command":"#{File.expand_path(__FILE__)}","args":["mcp"]}}}
  HELP
end
"""#
    }

    private static let commandDispatch = #"""
command = ARGV.shift
command = "mcp" if MOBILE_CONTROL_ONLY
begin
  case command
  when "--version", "-v", "version" then puts VERSION
  when "tabs" then command_tabs(ARGV)
  when "agent" then command_agent(ARGV)
  when "attention" then command_attention(ARGV)
  when "wait" then command_wait(ARGV)
  when "project" then command_project(ARGV)
  when "preview" then command_preview(ARGV)
  when "secret" then command_secret(ARGV)
  when "screen" then command_screen(ARGV)
  when "plugin" then command_plugin(ARGV)
  when "history" then command_history(ARGV)
  when "commands" then command_commands(ARGV)
  when "input" then command_input(ARGV)
  when "key" then command_key(ARGV)
  when "tab" then command_create_tab(ARGV)
  when "ssh" then command_ssh_profile(ARGV)
  when "tunnels" then command_tunnels(ARGV)
  when "tunnel" then command_tunnel(ARGV)
  when "shortcuts" then command_shortcuts(ARGV)
  when "shortcut" then command_shortcut(ARGV)
  when "mcp" then command_mcp
  when nil, "help", "--help", "-h" then command_help
  else
    raise "Unknown command: #{command}"
  end
rescue => e
  abort redact_tool_text(e.message)
end
"""#
}
