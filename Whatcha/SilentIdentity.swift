import Foundation
import Security
import WhatchaCore

enum IdentityStorageError: Error, Equatable {
    case read(OSStatus)
    case invalidSeed
    case write(OSStatus)
}

extension Identity {
    static func loadFromKeychain(
        read: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>) -> OSStatus = { SecItemCopyMatching($0, $1) },
        write: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
    ) throws -> Identity {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ai.openonion.whatcha.identity",
            kSecAttrAccount as String: "ed25519-seed"
        ]
        var found: CFTypeRef?
        var lookup = query
        lookup[kSecReturnData as String] = true
        let status = read(lookup as CFDictionary, &found)
        switch status {
        case errSecSuccess:
            guard let data = found as? Data, let identity = try? Identity(seed: data) else {
                throw IdentityStorageError.invalidSeed
            }
            return identity
        case errSecItemNotFound:
            let identity = Identity()
            var entry = query
            entry[kSecValueData as String] = identity.seed
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = write(entry as CFDictionary)
            guard added == errSecSuccess else { throw IdentityStorageError.write(added) }
            return identity
        default:
            throw IdentityStorageError.read(status)
        }
    }
}
