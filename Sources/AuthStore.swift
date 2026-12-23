import Foundation
import Security

struct AuthCredentials: Equatable {
  let accessToken: String
  let accountID: String?
  var maskedToken: String {
    guard accessToken.count > 16 else { return "****" }
    return "\(accessToken.prefix(8))…\(accessToken.suffix(6))"
  }
}

enum AuthStore {
  private static let service = "io.github.tenoms.skydive-ios"
  private static let account = "codex-auth-json"

  private static var fallbackURL: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
    return base.appendingPathComponent("SkydiveiOS/auth.json")
  }

  static func parse(_ raw: Data) -> AuthCredentials? {
    if let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
      let tokens = (json["tokens"] as? [String: Any]) ?? json
      if let access = tokens["access_token"] as? String, !access.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        let aid = (tokens["account_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return AuthCredentials(accessToken: access.trimmingCharacters(in: .whitespacesAndNewlines), accountID: aid)
      }
    }
    let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("eyJ") && text.split(separator: ".").count >= 2 && text.count > 40 {
      return AuthCredentials(accessToken: text, accountID: nil)
    }
    return nil
  }

  static func save(rawText: String) throws -> AuthCredentials {
    guard let data = rawText.data(using: .utf8), let creds = parse(data) else {
      throw AppError("无法识别登录态。请粘贴完整的 ~/.codex/auth.json 内容或有效的 access_token。")
    }
    // Store normalized JSON in Keychain when available, with file fallback for unsandboxed TrollStore builds.
    var payload: [String: Any] = ["tokens": ["access_token": creds.accessToken]]
    if let aid = creds.accountID {
      var t = payload["tokens"] as! [String: Any]
      t["account_id"] = aid
      payload["tokens"] = t
    }
    let encoded = try JSONSerialization.data(withJSONObject: payload, options: [])

    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(query as CFDictionary)
    var add = query
    add[kSecValueData as String] = encoded
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let status = SecItemAdd(add as CFDictionary, nil)
    if status != errSecSuccess {
      try FileManager.default.createDirectory(at: fallbackURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try encoded.write(to: fallbackURL, options: [.atomic])
    } else {
      try? FileManager.default.removeItem(at: fallbackURL)
    }
    return creds
  }

  static func load() -> AuthCredentials? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
       let data = item as? Data, let creds = parse(data) {
      return creds
    }
    if let data = try? Data(contentsOf: fallbackURL), let creds = parse(data) {
      return creds
    }
    return nil
  }

  static func clear() {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(query as CFDictionary)
    try? FileManager.default.removeItem(at: fallbackURL)
  }
}
