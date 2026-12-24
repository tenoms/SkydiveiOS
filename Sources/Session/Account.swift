import Foundation
import Security

/// The ChatGPT sign-in taken over from Codex on the Mac. Kept in the keychain, or in a file where the keychain is not available.
struct Account: Equatable {
  let token: String, id: String?
  var masked: String { token.count > 16 ? "\(token.prefix(8))…\(token.suffix(6))" : "****" }

  private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.github.tenoms.skydive-ios", kSecAttrAccount: "codex-auth-json"]
  private static let file = appFile("auth.json")

  /// Accepts the contents of auth.json, or just an access token.
  init?(_ data: Data) {
    let text = String(decoding: data, as: UTF8.self).trimmed, json = Message(json: data) ?? [:]
    let tokens = json["tokens"] as? Message ?? json, access = tokens.text("access_token").trimmed
    let bare = text.hasPrefix("eyJ") && text.contains(".") && text.count > 40
    guard !access.isEmpty || bare else { return nil }
    (token, id) = access.isEmpty ? (text, nil) : (access, tokens.text("account_id").isEmpty ? nil : tokens.text("account_id"))
  }

  static func load() -> Account? {
    var found: CFTypeRef?
    SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
    return (found as? Data).flatMap(Account.init) ?? (try? Data(contentsOf: file)).flatMap(Account.init)
  }

  func save() throws {
    Self.clear()
    let data = (["tokens": ["access_token": token, "account_id": id ?? ""]] as Message).json
    let entry = Self.item.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
    if SecItemAdd(entry as CFDictionary, nil) != errSecSuccess { try data.write(to: Self.file, options: .atomic) }
  }

  static func clear() {
    SecItemDelete(item as CFDictionary)
    try? FileManager.default.removeItem(at: file)
  }
}
