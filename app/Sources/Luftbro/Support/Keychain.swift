import Foundation
import Security

/// The OpenSubtitles password, in the login keychain. Luftbro is signed
/// ad hoc, so to macOS each version is another app: rather than put up the
/// system's password dialog after an update, a password it may not read counts
/// as missing, and the sign-in is asked for again.
enum Keychain {
    private static let service = "Luftbro OpenSubtitles"

    static func password(for account: String) -> String? {
        quietly {
            var query = item(account)
            query[kSecReturnData] = true
            var found: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }

    /// False when it couldn't be saved (the sign-in then lasts until Luftbro quits).
    @discardableResult
    static func save(_ password: String, for account: String) -> Bool {
        remove(account)
        return quietly {
            var new = item(account)
            new[kSecValueData] = Data(password.utf8)
            return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
        }
    }

    static func remove(_ account: String) {
        let status = quietly { SecItemDelete(item(account) as CFDictionary) }
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        // Saved by another version: macOS won't let this one delete it, but
        // its own tool may. Only names are passed, never the password.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["delete-generic-password", "-s", service, "-a", account]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }

    private static func item(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// Without the system's dialogs: asking counts as no.
    private static func quietly<T>(_ body: () -> T) -> T {
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return body()
    }
}
