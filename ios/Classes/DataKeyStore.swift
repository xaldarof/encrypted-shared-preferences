import Foundation
import Security

/// When the store's data key can be read.
public enum KeyAccessibility: Equatable {
  /// After the first unlock following a restart; never leaves this device.
  /// Data is excluded from backups, since the key would not be restored.
  case afterFirstUnlockThisDeviceOnly
  /// After the first unlock; the key travels with encrypted backups (iCloud
  /// or an encrypted computer backup) to a new device, and so does the data.
  case afterFirstUnlock

  var attribute: CFString {
    switch self {
    case .afterFirstUnlockThisDeviceOnly: return kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    case .afterFirstUnlock: return kSecAttrAccessibleAfterFirstUnlock
    }
  }

  var leavesDevice: Bool { self == .afterFirstUnlock }
}

/// The lifecycle of a data-key version during rotation.
public enum KeyState: String {
  case active
  /// Created by a rotation that has not committed yet.
  case pending
  /// Replaced by a committed rotation; deleted on the next open.
  case retired
}

/// Holds a store's data keys (DEKs), one per key version. On iOS the
/// Keychain itself is the hardware-protected store: the Secure Enclave does
/// not hold symmetric keys, but it protects the Keychain's class keys.
public protocol DataKeyStore: AnyObject {
  /// Every stored version and its state.
  func versions() throws -> [UInt32: KeyState]
  /// Generates and stores a new random 256-bit key for [version].
  func create(version: UInt32, state: KeyState) throws -> Data
  /// Throws `EspError.keyUnavailable` when missing, `.locked` before first unlock.
  func read(version: UInt32) throws -> Data
  func setState(_ state: KeyState, version: UInt32) throws
  func delete(version: UInt32) throws
  func deleteAll() throws
  /// Applies [accessibility] to existing keys.
  func update(accessibility: KeyAccessibility) throws
  var isHardwareBacked: Bool? { get }
}

/// Generic-password Keychain items: service = this plugin, account =
/// `<store>.dek.v<N>`, label = `esp.<store>` (used to delete every version).
/// Never synchronised through iCloud Keychain.
final class KeychainDataKeyStore: DataKeyStore {
  private static let service = "io.github.xaldarof.encrypt_shared_preferences"
  private let storeName: String
  private var accessibility: KeyAccessibility

  init(storeName: String, accessibility: KeyAccessibility) {
    self.storeName = storeName
    self.accessibility = accessibility
  }

  private func baseQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecAttrLabel as String: "esp.\(storeName)",
      kSecAttrSynchronizable as String: false,
    ]
  }

  private func query(version: UInt32) -> [String: Any] {
    var q = baseQuery()
    q[kSecAttrAccount as String] = "\(storeName).dek.v\(version)"
    return q
  }

  private static func error(_ status: OSStatus, _ what: String) -> EspError {
    switch status {
    case errSecItemNotFound: return .keyUnavailable("\(what): key is missing")
    case errSecInteractionNotAllowed:
      return .locked("\(what): the device has not been unlocked since it started")
    default: return .keyUnavailable("\(what): keychain error \(status)")
    }
  }

  func versions() throws -> [UInt32: KeyState] {
    var q = baseQuery()
    q[kSecReturnAttributes as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitAll
    var result: AnyObject?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return [:] }
    guard status == errSecSuccess, let items = result as? [[String: Any]] else {
      throw Self.error(status, "keychain lookup")
    }
    let prefix = "\(storeName).dek.v"
    var found: [UInt32: KeyState] = [:]
    for item in items {
      guard let account = item[kSecAttrAccount as String] as? String, account.hasPrefix(prefix),
        let version = UInt32(account.dropFirst(prefix.count))
      else { continue }
      let state = (item[kSecAttrDescription as String] as? String).flatMap(KeyState.init) ?? .active
      found[version] = state
    }
    return found
  }

  func create(version: UInt32, state: KeyState) throws -> Data {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw EspError.io("secure random generation failed")
    }
    let key = Data(bytes)
    SecItemDelete(query(version: version) as CFDictionary)
    var q = query(version: version)
    q[kSecValueData as String] = key
    q[kSecAttrAccessible as String] = accessibility.attribute
    q[kSecAttrDescription as String] = state.rawValue
    let status = SecItemAdd(q as CFDictionary, nil)
    guard status == errSecSuccess else { throw Self.error(status, "keychain add") }
    return key
  }

  func setState(_ state: KeyState, version: UInt32) throws {
    let status = SecItemUpdate(
      query(version: version) as CFDictionary,
      [kSecAttrDescription as String: state.rawValue] as CFDictionary)
    guard status == errSecSuccess else { throw Self.error(status, "keychain update") }
  }

  func delete(version: UInt32) throws {
    let status = SecItemDelete(query(version: version) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Self.error(status, "keychain delete")
    }
  }

  func read(version: UInt32) throws -> Data {
    var q = query(version: version)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: AnyObject?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data else {
      throw Self.error(status == errSecSuccess ? errSecItemNotFound : status, "keychain read")
    }
    guard data.count == 32 else { throw EspError.keyUnavailable("keychain key is malformed") }
    return data
  }

  func deleteAll() throws {
    let status = SecItemDelete(baseQuery() as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Self.error(status, "keychain delete")
    }
  }

  func update(accessibility: KeyAccessibility) throws {
    self.accessibility = accessibility
    let status = SecItemUpdate(
      baseQuery() as CFDictionary,
      [kSecAttrAccessible as String: accessibility.attribute] as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Self.error(status, "keychain update")
    }
  }

  var isHardwareBacked: Bool? {
    #if targetEnvironment(simulator)
      return false
    #else
      // Every device that runs iOS 13 has a Secure Enclave protecting the
      // Keychain's class keys.
      return true
    #endif
  }
}

/// Whole-file atomic writes with Data Protection until first unlock.
enum AtomicFiles {
  static func read(_ url: URL) throws -> Data? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    do {
      return try Data(contentsOf: url)
    } catch CocoaError.fileReadNoPermission {
      throw EspError.locked("the device has not been unlocked since it started")
    } catch {
      throw EspError.io("cannot read \(url.lastPathComponent)")
    }
  }

  static func write(_ url: URL, _ data: Data) throws {
    do {
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      throw EspError.io("cannot write \(url.lastPathComponent)")
    }
  }

  /// Writes [data] next to [url] without replacing it, so it can be checked
  /// before `commitStaged` makes it current.
  static func writeStaged(_ url: URL, _ data: Data) throws -> URL {
    let staged = stagedURL(url)
    do {
      try data.write(to: staged, options: [.completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      throw EspError.io("cannot write \(url.lastPathComponent)")
    }
    return staged
  }

  /// Replaces [url] with [staged] in one rename.
  static func commitStaged(_ staged: URL, _ url: URL) throws {
    guard rename(staged.path, url.path) == 0 else {
      try? FileManager.default.removeItem(at: staged)
      throw EspError.io("cannot replace \(url.lastPathComponent)")
    }
  }

  static func discardStaged(_ url: URL) {
    try? FileManager.default.removeItem(at: stagedURL(url))
  }

  static func stagedURL(_ url: URL) -> URL { url.appendingPathExtension("tmp") }

  static func delete(_ url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    do {
      try FileManager.default.removeItem(at: url)
    } catch {
      throw EspError.io("cannot delete \(url.lastPathComponent)")
    }
  }
}
