import Foundation
import Security

/// Guarda la clave de API en el llavero de este iPhone. No se sincroniza con iCloud.
enum KeyStore {
  private static let query: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword,
    kSecAttrService: "anthropic-api-key",
    kSecAttrAccount: "default",
  ]

  static func load() -> String? {
    var search = query
    search[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// Devuelve `false` si el llavero rechazó la operación.
  static func save(_ key: String) -> Bool {
    guard delete() else { return false }
    var item = query
    item[kSecValueData] = Data(key.utf8)
    item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }

  static func delete() -> Bool {
    let status = SecItemDelete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }
}
