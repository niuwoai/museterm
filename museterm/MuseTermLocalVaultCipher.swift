import CryptoKit
import Foundation

/// Shared AES-GCM encoding for file-backed vaults. Each vault supplies its own key.
nonisolated enum MuseTermLocalVaultCipher {
    enum Failure: Error { case invalidSealedBox }

    static func seal(_ value: Data, using key: SymmetricKey, authenticating context: Data = Data()) throws -> Data {
        let sealed = try AES.GCM.seal(value, using: key, authenticating: context)
        guard let combined = sealed.combined else { throw Failure.invalidSealedBox }
        return combined
    }

    static func open(_ combined: Data, using key: SymmetricKey, authenticating context: Data = Data()) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: key, authenticating: context)
    }
}
