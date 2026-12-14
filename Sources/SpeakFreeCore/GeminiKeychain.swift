import Foundation
import LocalAuthentication
import Security

public struct GeminiKeychain: Sendable {
    public enum Status: Equatable, Sendable {
        case missing, saved, needsAccess
    }

    public init() {}

    private var identity: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.speakfree.app.gemini",
            kSecAttrAccount as String: "api-key"
        ]
    }

    public func status() -> Status {
        do { return try read() == nil ? .missing : .saved }
        catch { return .needsAccess }
    }

    public func read(allowInteraction: Bool = false) throws -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try validate(status)
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw SpeakFreeError.message("The saved Gemini key could not be read.")
        }
        return key
    }

    public func save(_ draft: String) throws {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 1024,
              !key.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }) else {
            throw SpeakFreeError.message("Enter a Gemini API key without spaces or line breaks.")
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let attributes = identity.merging(value) { _, data in data }
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try validate(SecItemUpdate(identity as CFDictionary, value as CFDictionary))
        } else {
            try validate(status)
        }
    }

    public func remove() throws {
        let status = SecItemDelete(identity as CFDictionary)
        if status != errSecItemNotFound { try validate(status) }
    }

    private func validate(_ status: OSStatus) throws {
        if status == errSecSuccess { return }
        if status == errSecInteractionNotAllowed || status == errSecAuthFailed || status == errSecUserCanceled {
            throw SpeakFreeError.message("SpeakFree needs access to its Gemini key. Review Keychain access in Gemini settings.")
        }
        throw SpeakFreeError.message("The macOS Keychain operation failed (\(status)).")
    }
}