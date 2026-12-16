import CryptoKit
import Foundation

public struct EncryptedVaultEnvelope: Codable, Sendable {
    public var vaultId: String
    public var version: Int
    public var updatedAt: Date
    public var nonceB64: String
    public var ciphertextB64: String
    public var tagB64: String

    public init(vaultId: String, version: Int, updatedAt: Date, nonceB64: String, ciphertextB64: String, tagB64: String) {
        self.vaultId = vaultId
        self.version = version
        self.updatedAt = updatedAt
        self.nonceB64 = nonceB64
        self.ciphertextB64 = ciphertextB64
        self.tagB64 = tagB64
    }
}

public struct SyncStatusResult: Codable, Sendable {
    public var ok: Bool
    public var direction: String
    public var version: Int
    public var mergeSummary: VaultMergeSummary?
    public var message: String
}

/// Client-side AES-256-GCM end-to-end encrypted sync client.
/// The sync relay ONLY ever sees opaque ciphertext (nonce + ciphertext + tag), never plaintext memories or voice notes.
/// Wire format is byte-for-byte compatible with Android's AES/GCM/NoPadding implementation.
public struct VaultSyncClient: Sendable {
    public static func generateSyncKeyBase64() -> String {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { Data($0).base64EncodedString() }
    }

    public static func encryptBundle(
        _ bundle: PortableVaultBundle,
        vaultId: String,
        version: Int,
        keyBase64: String
    ) throws -> EncryptedVaultEnvelope {
        guard let keyData = Data(base64Encoded: keyBase64), keyData.count == 32 else {
            throw NSError(domain: "CommHarness.Sync", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid 256-bit base64 sync key"])
        }
        let key = SymmetricKey(data: keyData)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let plaintext = try enc.encode(bundle)

        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce)

        return EncryptedVaultEnvelope(
            vaultId: vaultId,
            version: version,
            updatedAt: Date(),
            nonceB64: Data(nonce).base64EncodedString(),
            ciphertextB64: sealed.ciphertext.base64EncodedString(),
            tagB64: sealed.tag.base64EncodedString()
        )
    }

    public static func decryptBundle(
        _ envelope: EncryptedVaultEnvelope,
        keyBase64: String
    ) throws -> PortableVaultBundle {
        guard let keyData = Data(base64Encoded: keyBase64), keyData.count == 32,
              let nonceData = Data(base64Encoded: envelope.nonceB64),
              let cipherData = Data(base64Encoded: envelope.ciphertextB64),
              let tagData = Data(base64Encoded: envelope.tagB64) else {
            throw NSError(domain: "CommHarness.Sync", code: 400, userInfo: [NSLocalizedDescriptionKey: "Malformed encrypted sync envelope"])
        }
        let key = SymmetricKey(data: keyData)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: cipherData, tag: tagData)
        let plaintext = try AES.GCM.open(box, using: key)

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(PortableVaultBundle.self, from: plaintext)
    }

    public static func push(
        bundle: PortableVaultBundle,
        syncServerURL: String,
        vaultId: String,
        syncKeyBase64: String,
        authToken: String
    ) async throws -> SyncStatusResult {
        let base = syncServerURL.hasSuffix("/") ? String(syncServerURL.dropLast()) : syncServerURL
        guard let url = URL(string: "\(base)/v1/sync/\(vaultId)") else {
            throw URLError(.badURL)
        }
        let env = try encryptBundle(bundle, vaultId: vaultId, version: Int(Date().timeIntervalSince1970), keyBase64: syncKeyBase64)
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        req.httpBody = try enc.encode(env)

        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return SyncStatusResult(ok: true, direction: "push", version: env.version, mergeSummary: nil, message: "Encrypted vault pushed (E2EE).")
    }

    public static func pull(
        syncServerURL: String,
        vaultId: String,
        syncKeyBase64: String,
        authToken: String
    ) async throws -> (bundle: PortableVaultBundle, version: Int) {
        let base = syncServerURL.hasSuffix("/") ? String(syncServerURL.dropLast()) : syncServerURL
        guard let url = URL(string: "\(base)/v1/sync/\(vaultId)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let env = try dec.decode(EncryptedVaultEnvelope.self, from: data)
        let bundle = try decryptBundle(env, keyBase64: syncKeyBase64)
        return (bundle, env.version)
    }
}
