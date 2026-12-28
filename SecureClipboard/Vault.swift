import CryptoKit
import Foundation
import LocalAuthentication

/// The key that guards the vault. The app uses `EnclaveRootKey`; tests use a
/// software key, because Touch ID can't be automated.
protocol RootKey {
    var publicKey: P256.KeyAgreement.PublicKey { get }
    /// Needs a context the user has already authenticated.
    func sharedSecret(with key: P256.KeyAgreement.PublicKey, context: LAContext) throws -> SharedSecret
}

/// A private key that never leaves the Secure Enclave, and that the Enclave
/// only uses after Touch ID or the account password. Not saved: a new one is
/// made at each launch.
struct EnclaveRootKey: RootKey {
    private let dataRepresentation: Data // encrypted by the Enclave, useless elsewhere
    let publicKey: P256.KeyAgreement.PublicKey

    static func accessControl() throws -> SecAccessControl {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], &error
        ) else {
            throw error?.takeRetainedValue() ?? VaultError.unavailable
        }
        return access
    }

    init() throws {
        guard SecureEnclave.isAvailable else { throw VaultError.unavailable }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: Self.accessControl())
        dataRepresentation = key.dataRepresentation
        publicKey = key.publicKey
    }

    func sharedSecret(with key: P256.KeyAgreement.PublicKey, context: LAContext) throws -> SharedSecret {
        try SecureEnclave.P256.KeyAgreement.PrivateKey(
            dataRepresentation: dataRepresentation, authenticationContext: context
        ).sharedSecretFromKeyAgreement(with: key)
    }
}

enum VaultError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "The Secure Enclave isn't available, so clipboard history can't be protected and isn't being recorded."
    }
}

/// Encrypts without being able to decrypt until the user unlocks it.
///
/// Entries are sealed to a public key, so copying keeps being recorded while
/// locked. The matching private key is itself encrypted to the root key, and is
/// only in memory between `unlock` and `lock`.
final class Vault {
    /// Several pieces of data under one single-use AES-256-GCM key.
    struct Sealed {
        fileprivate let ephemeralPublicKey: Data
        let parts: [Data]
    }

    /// What unlocking needs. Immutable, so it can be used off the main thread.
    struct LockedKey {
        fileprivate let root: RootKey
        fileprivate let ephemeralPublicKey: P256.KeyAgreement.PublicKey
        fileprivate let wrappedPrivateKey: Data
        fileprivate let publicKey: Curve25519.KeyAgreement.PublicKey

        func unwrap(context: LAContext) throws -> Curve25519.KeyAgreement.PrivateKey {
            let secret = try root.sharedSecret(with: ephemeralPublicKey, context: context)
            let key = Vault.deriveKey(secret, ephemeral: ephemeralPublicKey.rawRepresentation,
                                      recipient: root.publicKey.rawRepresentation)
            var raw = try AES.GCM.open(AES.GCM.SealedBox(combined: wrappedPrivateKey), using: key)
            defer { raw.resetBytes(in: raw.startIndex..<raw.endIndex) }
            return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
        }
    }

    private let makeRootKey: () throws -> RootKey
    private var cachedLockedKey: LockedKey?
    private var privateKey: Curve25519.KeyAgreement.PrivateKey?

    init(makeRootKey: @escaping () throws -> RootKey = { try EnclaveRootKey() }) {
        self.makeRootKey = makeRootKey
    }

    var isUnlocked: Bool { privateKey != nil }

    /// Created on first use. If that fails nothing can be sealed, and the next
    /// call tries again.
    func lockedKey() throws -> LockedKey {
        if let cachedLockedKey { return cachedLockedKey }
        let root = try makeRootKey()
        let vaultKey = Curve25519.KeyAgreement.PrivateKey()
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: root.publicKey)
        let key = Self.deriveKey(secret, ephemeral: ephemeral.publicKey.rawRepresentation,
                                 recipient: root.publicKey.rawRepresentation)
        var raw = vaultKey.rawRepresentation
        defer { raw.resetBytes(in: raw.startIndex..<raw.endIndex) }
        guard let wrapped = try AES.GCM.seal(raw, using: key).combined else { throw VaultError.unavailable }
        let locked = LockedKey(root: root, ephemeralPublicKey: ephemeral.publicKey,
                               wrappedPrivateKey: wrapped, publicKey: vaultKey.publicKey)
        cachedLockedKey = locked
        return locked
    }

    func unlock(with key: Curve25519.KeyAgreement.PrivateKey) {
        privateKey = key
    }

    func lock() {
        privateKey = nil
    }

    /// Works while locked. The single-use private key is dropped on return.
    func seal(_ parts: [Data]) -> Sealed? {
        guard let recipient = try? lockedKey().publicKey else { return nil }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ephemeralPublic = ephemeral.publicKey.rawRepresentation
        guard let secret = try? ephemeral.sharedSecretFromKeyAgreement(with: recipient) else { return nil }
        let key = Self.deriveKey(secret, ephemeral: ephemeralPublic, recipient: recipient.rawRepresentation)
        // Each part gets its own random nonce.
        let sealed = parts.compactMap { try? AES.GCM.seal($0, using: key).combined }
        guard sealed.count == parts.count else { return nil }
        return Sealed(ephemeralPublicKey: ephemeralPublic, parts: sealed)
    }

    /// Returns nil while locked.
    func open(_ sealed: Sealed, part: Int) -> Data? {
        guard let privateKey, sealed.parts.indices.contains(part),
              let ephemeral = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: sealed.ephemeralPublicKey),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: ephemeral),
              let box = try? AES.GCM.SealedBox(combined: sealed.parts[part]) else { return nil }
        let key = Self.deriveKey(secret, ephemeral: sealed.ephemeralPublicKey,
                                 recipient: privateKey.publicKey.rawRepresentation)
        return try? AES.GCM.open(box, using: key)
    }

    private static func deriveKey(_ secret: SharedSecret, ephemeral: Data, recipient: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(),
                                       sharedInfo: Data("SecureClipboard v1".utf8) + ephemeral + recipient,
                                       outputByteCount: 32)
    }
}
