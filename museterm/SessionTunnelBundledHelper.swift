import Foundation

enum SessionTunnelHelperPlatform: String, CaseIterable, Equatable {
    case linuxAMD64 = "linux-amd64"
    case linuxARM64 = "linux-arm64"
    case darwinAMD64 = "darwin-amd64"
    case darwinARM64 = "darwin-arm64"

    var resourceName: String {
        "museterm-tunnel-\(rawValue)"
    }

    static func detect(operatingSystem: String, architecture: String) -> Self? {
        let normalizedOS = operatingSystem.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedArchitecture = architecture
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch (normalizedOS, normalizedArchitecture) {
        case ("linux", "x86_64"), ("linux", "amd64"):
            return .linuxAMD64
        case ("linux", "aarch64"), ("linux", "arm64"):
            return .linuxARM64
        case ("darwin", "x86_64"), ("darwin", "amd64"):
            return .darwinAMD64
        case ("darwin", "arm64"), ("darwin", "aarch64"):
            return .darwinARM64
        default:
            return nil
        }
    }

    static func detect(probeData: String) -> Self? {
        let components = probeData.split(separator: "|", omittingEmptySubsequences: false)
        guard components.count >= 2 else { return nil }
        return detect(
            operatingSystem: String(components[0]),
            architecture: String(components[1])
        )
    }
}

enum SessionTunnelBundledHelper {
    static let resourceSubdirectory = "SessionTunnelHelpers"

    struct Artifact: Equatable {
        let data: Data
        let isGzipCompressed: Bool
    }

    static func data(
        for platform: SessionTunnelHelperPlatform,
        bundle: Bundle = .main
    ) -> Data? {
        let candidates = [
            bundle.url(
                forResource: platform.resourceName,
                withExtension: nil,
                subdirectory: resourceSubdirectory
            ),
            bundle.url(forResource: platform.resourceName, withExtension: nil),
            bundle.resourceURL?
                .appendingPathComponent(resourceSubdirectory, isDirectory: true)
                .appendingPathComponent(platform.resourceName, isDirectory: false)
        ]
        for case let url? in candidates {
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    static func compressedData(
        for platform: SessionTunnelHelperPlatform,
        bundle: Bundle = .main
    ) -> Data? {
        let candidates = [
            bundle.url(
                forResource: platform.resourceName,
                withExtension: "gz",
                subdirectory: resourceSubdirectory
            ),
            bundle.url(forResource: platform.resourceName, withExtension: "gz"),
            bundle.resourceURL?
                .appendingPathComponent(resourceSubdirectory, isDirectory: true)
                .appendingPathComponent("\(platform.resourceName).gz", isDirectory: false),
            bundle.resourceURL?
                .appendingPathComponent("\(platform.resourceName).gz", isDirectory: false)
        ]
        for case let url? in candidates {
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    static func artifact(
        for platform: SessionTunnelHelperPlatform,
        bundle: Bundle = .main
    ) -> Artifact? {
        if let data = compressedData(for: platform, bundle: bundle) {
            return Artifact(data: data, isGzipCompressed: true)
        }
        if let data = data(for: platform, bundle: bundle) {
            return Artifact(data: data, isGzipCompressed: false)
        }
        return nil
    }

    static func platformProbeCommand(token: String) -> String {
        let script = [
            "_mst_os=$(uname -s 2>/dev/null || printf unknown)",
            "_mst_arch=$(uname -m 2>/dev/null || printf unknown)",
            "printf '\\n{\"v\":1,\"token\":\"%s\",\"type\":\"platform\",\"data\":\"%s|%s\"}\\n' \(SessionTunnelRemoteHelper.shellQuoted(token)) \"$_mst_os\" \"$_mst_arch\""
        ].joined(separator: ";")
        return "/bin/sh -c \(SessionTunnelRemoteHelper.shellQuoted(script))\n"
    }

    static func platformProbeInputBytes(token: String) -> [UInt8] {
        terminalInputBytes(platformProbeCommand(token: token))
    }

    static func loaderCommand(
        configuration: SessionTunnelConfiguration,
        token: String,
        payloadByteCount: Int,
        isGzipCompressed: Bool
    ) -> String {
        let decode = isGzipCompressed
            ? #"base64 "$d" <"$p/i" >"$p/b"&&gzip -dc "$p/b">"$p/f""#
            : #"base64 "$d" <"$p/i">"$p/f""#
        // Only one block is in flight. Check the cumulative file size because
        // head can return success at EOF after reading fewer bytes than requested.
        let script = [
            #"m(){ printf '\n{"v":1,"token":"%s","type":"%s","data":"%s"}\n' "$t" "$1" "$2"; }"#,
            #"t=$3;o=$(stty -g)||exit 1;p=$(mktemp -d)||exit 1"#,
            #"trap 'c=$?;rm -f "$p/"[bfi];rmdir "$p";stty "$o"&&m shell_ready "$c"' 0"#,
            #"trap 'exit 1' 1 2 15"#,
            "stty raw -echo isig -noflsh intr '^C' min 0 time \(SessionTunnelUpload.idleDeciseconds)||exit 1",
            "m loader_ready ''",
            "n=\(payloadByteCount);i=0;k=\(SessionTunnelUpload.chunkBytes)",
            #"while [ "$i" -lt "$n" ];do r=$((n-i));[ "$r" -gt "$k" ]&&r=$k;head -c "$r">>"$p/i"||exit 74;i=$((i+r));[ "$(wc -c <"$p/i")" -eq "$i" ]||exit 74;m loader_ack "$i";done"#,
            #"base64 -d </dev/null >/dev/null 2>&1&&d=-d||d=-D"#,
            "\(decode)||exit 1",
            #"stty min 1 time 0&&chmod 700 "$p/f"&&"$p/f" "$@""#
        ].joined(separator: ";")
        let arguments = [configuration.targetHost, String(configuration.targetPort), token]
            .map(SessionTunnelRemoteHelper.shellQuoted).joined(separator: " ")
        return "/bin/sh -c \(SessionTunnelRemoteHelper.shellQuoted(script)) sh \(arguments)\n"
    }

    static func loaderInputBytes(
        configuration: SessionTunnelConfiguration,
        token: String,
        payloadByteCount: Int,
        isGzipCompressed: Bool = false
    ) -> [UInt8] {
        terminalInputBytes(
            loaderCommand(
                configuration: configuration,
                token: token,
                payloadByteCount: payloadByteCount,
                isGzipCompressed: isGzipCompressed
            )
        )
    }

    static func helperPayload(_ payload: Data) -> [UInt8] {
        Array(payload.base64EncodedString().utf8)
    }

    static func terminalInputBytes(_ command: String) -> [UInt8] {
        var bytes = Array(command.utf8)
        if bytes.last == 0x0A {
            bytes[bytes.count - 1] = 0x0D
        }
        return bytes
    }
}
