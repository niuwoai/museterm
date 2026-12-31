import Foundation

enum OpsTemplate: String, CaseIterable, Identifiable, Codable {
    case resources, load, docker, nginx, certificate

    var id: String { rawValue }
    var title: String { L10n.string("ops.template.\(rawValue)") }
    var hint: String { L10n.string("ops.rule.\(rawValue)") }
}

struct OpsCertificateFile: Equatable {
    let path: String

    // Only a public PEM file path is accepted. Keep the shell argument alphabet
    // narrow and reject traversal, common private key filenames and globbing.
    init?(_ path: String) {
        guard path.utf8.count <= 256, path.first == "/", !path.contains("//"),
              path.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || "-_./".utf8.contains($0) }),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              let file = path.lowercased().split(separator: "/").last,
              [".pem", ".crt", ".cer"].contains(where: { file.hasSuffix($0) }),
              !file.contains("privkey"), !file.contains("private"), !file.hasSuffix("key.pem") else { return nil }
        self.path = path
    }
}

struct OpsHealthSelection: Equatable, Codable {
    var templates: Set<OpsTemplate> = [.resources]
    var certificatePath = ""

    var error: String? {
        if templates.isEmpty { return L10n.string("ops.templates.empty") }
        if templates.contains(.certificate), OpsCertificateFile(certificatePath) == nil {
            return L10n.string("ops.certificate.invalid")
        }
        return nil
    }

    var metrics: [OpsMetric] {
        guard error == nil else { return [] }
        return OpsTemplate.allCases.filter(templates.contains).flatMap { template -> [OpsMetric] in
            switch template {
            case .resources: return [.disk, .inodes, .memory]
            case .load: return OpsLoadWindow.allCases.map { .load($0) }
            case .docker: return [.docker]
            case .nginx: return [.nginx]
            case .certificate: return OpsCertificateFile(certificatePath).map { [.certificate($0)] } ?? []
            }
        }
    }
}

enum OpsLoadWindow: Int, CaseIterable {
    case one = 1, five = 5, fifteen = 15

    var column: Int {
        switch self {
        case .one: return 1
        case .five: return 2
        case .fifteen: return 3
        }
    }
}

enum OpsMetric: Equatable {
    case disk, inodes, memory, docker, nginx
    case certificate(OpsCertificateFile)
    case load(OpsLoadWindow)

    var template: OpsTemplate {
        switch self {
        case .disk, .inodes, .memory: return .resources
        case .load: return .load
        case .docker: return .docker
        case .nginx: return .nginx
        case .certificate: return .certificate
        }
    }

    var measure: OpsMeasure {
        switch self {
        case .disk: return .disk
        case .inodes: return .inodes
        case .memory: return .memory
        case .load(.one): return .load1
        case .load(.five): return .load5
        case .load(.fifteen): return .load15
        case .docker: return .docker
        case .nginx: return .nginx
        case .certificate: return .certificate
        }
    }

    var title: String { measure.title }

    func status(for value: Int) -> OpsStatus {
        guard (0...9_999_999).contains(value) else { return .stopped(.unverified) }
        switch self {
        case .disk, .inodes, .memory:
            guard value <= 100 else { return .stopped(.unverified) }
            return value >= OpsStepResult.threshold ? .review : .passed
        case .load: return value >= 100 ? .review : .passed
        case .docker: return value > 0 ? .review : .passed
        case .nginx: return value == 0 ? .review : .passed
        case .certificate: return value <= 30 ? .review : .passed
        }
    }

    func display(_ value: Int) -> String { measure.display(value) }

    // A known probe failure is different from losing the shell receipt.
    func failure(_ code: Int32) -> OpsStatus {
        guard template != .resources else { return .failed(code) }
        switch (self, code) {
        case (.docker, 3): return .noRunningContainers
        case (.docker, 126): return .unavailable(.docker)
        case (.certificate, 66): return .unavailable(.file)
        case (.certificate, 65): return .unavailable(.certificate)
        case (_, 127): return .unavailable(.tool)
        default: return .failed(code)
        }
    }

    var command: String {
        switch self {
        case .disk, .inodes:
            let flags = self == .disk ? "-Pk" : "-Pi"
            return "LC_ALL=C command df \(flags) / | command awk " +
                #"'NR==2 && NF==6 && $NF=="/" && $5 ~ /^[0-9]+%$/ {print $5+0; ok=1} END {if (!ok) exit 1}'"#
        case .memory:
            return #"LC_ALL=C command awk '/^MemTotal:/ && $2~/^[0-9]+$/ && $3=="kB"{t=$2} /^MemAvailable:/ && $2~/^[0-9]+$/ && $3=="kB"{a=$2; ok=1} END {if(!ok || t<=0 || a<0 || a>t) exit 1; print int(100*(t-a)/t+0.5)}' /proc/meminfo"#
        case .load(let window):
            return "export LC_ALL=C; n=$(command getconf _NPROCESSORS_ONLN) || exit 127; " +
                #"command awk -v n="$n" 'NR==1 && n~/^[1-9][0-9]*$/ && $\#(window.column)~/^[0-9]+([.][0-9]+)?$/ {print int(100*$\#(window.column)/n); ok=1} END {if(!ok) exit 1}' /proc/loadavg"#
        case .docker: return Self.dockerProbe
        case .nginx: return Self.nginxProbe
        case .certificate(let file): return Self.expiryProbe(file)
        }
    }

    // Pin the local daemon, irrespective of the user's current Docker context.
    private static let dockerProbe = [
        "export LC_ALL=C; command -v docker >/dev/null || exit 127;",
        "unset DOCKER_HOST DOCKER_CONTEXT DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_CERT_PATH;",
        #"rows=$(command docker --host unix:///var/run/docker.sock ps -a --format '{{.State}}|{{.Status}}' 2>/dev/null) || exit 126;"#,
        #"builtin printf '%s\n' "$rows" | command awk -F'[|]' '"#,
        #"NF==0 {next} NF!=2 || $1!~/^(created|running|paused|restarting|removing|exited|dead)$/ {bad=1; next}"#,
        #"$1=="running" {up++} $1~/^(paused|restarting|dead)$/ || $2~/\(unhealthy\)/ || ($1=="exited" && $2!~/^Exited \(0\)/) {issues++}"#,
        "END {if(bad) exit 1; if(!up && !issues) exit 3; print issues+0}'"
    ].joined(separator: " ")

    private static let nginxProbe = [
        "export LC_ALL=C; set -o pipefail;",
        "command ps -eo comm=,stat=,args= | command awk '",
        #"$1=="nginx" && $2!~/^[ZXxTt]/ && $3=="nginx:" && $4=="worker" && $5=="process" && NF==5 {n++}"#,
        "END {if(!NR) exit 1; print n+0}'"
    ].joined(separator: " ")

    private static func expiryProbe(_ file: OpsCertificateFile) -> String {
        [
            "export LC_ALL=C; command -v openssl >/dev/null || exit 127;",
            "f='\(file.path)'; [ -f \"$f\" ] && [ -r \"$f\" ] || exit 66;",
            #"expiry=$(command openssl x509 -in "$f" -noout -enddate 2>/dev/null) || exit 65;"#,
            #"case "$expiry" in notAfter=?*) ;; *) exit 65 ;; esac;"#,
            #"end=$(command date -u -d "${expiry#notAfter=}" +%s) || exit 1; now=$(command date -u +%s) || exit 1;"#,
            #"command awk -v e="$end" -v n="$now" 'BEGIN {if(e!~/^-?[0-9]+$/ || n!~/^[0-9]+$/) exit 1; print (e<=n ? 0 : int((e-n+86399)/86400))}'"#
        ].joined(separator: " ")
    }
}

nonisolated enum OpsProbeIssue: String, Equatable, Codable, Sendable {
    case docker, file, certificate, tool
    var label: String { L10n.string("ops.unavailable.\(rawValue)") }
}
