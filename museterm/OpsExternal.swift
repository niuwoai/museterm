import Foundation
import Security
import LocalAuthentication

enum OpsChannel: String, Codable, CaseIterable {
    case webhook, slack, telegram, email
    var title: String { L10n.string("ops.channel.\(rawValue)") }
}

struct OpsRoute: Codable, Equatable {
    let id: UUID
    let channel: OpsChannel
    static let service = "im.some.museterm.alerts"

    func account(_ client: UUID) -> String { "\(client).\(channel.rawValue).\(id)" }

    func remove(for client: UUID) {
        MuseTermKeychain.delete(account: account(client), serviceName: Self.service)
    }

    func credentials(for client: UUID) throws -> OpsDestination {
        let account = account(client)
        if MuseTermKeychain.isUsingInMemoryTestStorage {
            let saved = MuseTermKeychain.load(account: account, serviceName: Self.service)
            return try JSONDecoder().decode(OpsDestination.self, from: Data(saved.utf8))
        }
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account, kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: context, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { throw OpsFailure.rejected }
        return try JSONDecoder().decode(OpsDestination.self, from: data)
    }
}

struct OpsDispatch: Codable, Equatable {
    enum Outcome: String, Codable { case unconfirmed, accepted, failed }
    let route: OpsRoute
    var outcome: Outcome = .unconfirmed
    var label: String { route.channel.title + " · " + L10n.string("ops.external.\(outcome.rawValue)") }
}

// Only the random route reference is written to the scheduler file.
struct OpsDestination: Codable {
    var secret = ""
    var recipient = ""
    var sender = ""

    private func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    func request(_ channel: OpsChannel, notice: OpsNotice?) throws -> URLRequest {
        guard !secret.isEmpty, secret.utf8.count <= 2048, recipient.count <= 254, sender.count <= 254,
              [secret, sender, recipient].allSatisfy({
                  $0.rangeOfCharacter(from: .controlCharacters.union(.whitespacesAndNewlines)) == nil
              }) else { throw OpsFailure.invalid }
        let title = L10n.string("ops.alert.title")
        let text = notice.map {
            [title, ISO8601DateFormatter().string(from: $0.date), $0.message, String($0.id.uuidString.prefix(8))]
                .joined(separator: " · ")
        } ?? L10n.string("ops.external.testMessage")
        var url: URL?
        var body: [String: Any] = ["text": text]
        switch channel {
        case .webhook, .slack:
            guard let hook = URL(string: secret), hook.scheme == "https", let host = hook.host,
                  !host.isEmpty, hook.user == nil, hook.password == nil, hook.fragment == nil,
                  !secret.contains("\\") else { throw OpsFailure.invalid }
            if channel == .slack {
                guard host.lowercased() == "hooks.slack.com", hook.port == nil,
                      hook.path.hasPrefix("/services/") else { throw OpsFailure.invalid }
            } else {
                body["event"] = notice?.status.rawValue ?? "test"
                body["id"] = notice?.id.uuidString
                body["review"] = notice?.review
                body["incomplete"] = notice?.incomplete
                body["recovered"] = notice?.recovered
            }
            url = hook
        case .telegram:
            guard matches(secret, #"^[0-9]+:[a-zA-Z0-9_-]+$"#),
                  matches(recipient, #"^(-?[0-9]+|@[a-zA-Z0-9_]+)$"#) else { throw OpsFailure.invalid }
            url = URL(string: "https://api.telegram.org/bot\(secret)/sendMessage")
            body["chat_id"] = recipient
        case .email:
            let mailbox = #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-zA-Z]{2,}$"#
            guard matches(sender, mailbox), matches(recipient, mailbox),
                  matches(secret, #"^[a-zA-Z0-9_-]+$"#) else { throw OpsFailure.invalid }
            url = URL(string: "https://api.resend.com/emails")
            body["from"] = sender
            body["to"] = [recipient]
            body["subject"] = notice == nil ? text : title
        }
        guard let url else { throw OpsFailure.invalid }
        var result = URLRequest(url: url, timeoutInterval: 12)
        result.httpMethod = "POST"
        result.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if channel == .email { result.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization") }
        result.httpBody = try JSONSerialization.data(withJSONObject: body)
        return result
    }
}

nonisolated final class OpsNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum OpsExternal {
    static func send(_ route: OpsRoute, client: UUID, notice: OpsNotice?) async throws {
        let request = try route.credentials(for: client).request(route.channel, notice: notice)
        try await submit(request, channel: route.channel, config: .ephemeral)
    }

    static func submit(_ request: URLRequest, channel: OpsChannel, config: URLSessionConfiguration) async throws {
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: OpsNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OpsFailure.rejected
        }
        if channel == .webhook { return }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 65_536 else { throw OpsFailure.invalid }
            data.append(byte)
        }
        guard accepted(data, by: channel) else { throw OpsFailure.rejected }
    }

    static func accepted(_ data: Data, by channel: OpsChannel) -> Bool {
        if channel == .slack { return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "ok" }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if channel == .telegram { return json["ok"] as? Bool == true }
        return (json["id"] as? String)?.isEmpty == false
    }
}

extension OpsAutomation {
    func configure(_ channel: OpsChannel?, for client: UUID, destination: OpsDestination) throws {
        var next = state
        guard let i = next.customers.firstIndex(where: { $0.id == client }) else { throw OpsFailure.invalid }
        let old = next.customers[i].route
        let route = channel.map { OpsRoute(id: UUID(), channel: $0) }
        if let route {
            _ = try destination.request(route.channel, notice: nil)
            let json = String(decoding: try JSONEncoder().encode(destination), as: UTF8.self)
            try MuseTermKeychain.save(json, account: route.account(client), serviceName: OpsRoute.service)
        }
        next.customers[i].route = route
        guard persist(next) else { route?.remove(for: client); throw OpsFailure.invalid }
        old?.remove(for: client)
    }

    func dispatch(_ notice: OpsNotice, route: OpsRoute, client: UUID) {
        enqueue { [weak self] in
            guard let self, self.state.customer(client)?.route == route, notice.customerID == client else { return }
            let outcome: OpsDispatch.Outcome
            do {
                try await self.sendAlert(route, client, notice)
                outcome = .accepted
            } catch OpsFailure.rejected { outcome = .failed }
            catch { outcome = .unconfirmed }
            var next = self.state
            guard let index = next.notices.firstIndex(where: { $0.id == notice.id }) else { return }
            next.notices[index].dispatch?.outcome = outcome
            self.persist(next)
        }
    }
}
