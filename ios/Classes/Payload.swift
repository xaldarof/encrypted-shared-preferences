import CryptoKit
import Foundation

/// Mirrors `ValueType` in `lib/src/format/payload.dart`.
public enum ValueType: String, CaseIterable {
  case string = "s"
  case integer = "i"
  case decimal = "d"
  case boolean = "b"
  case stringList = "l"
  /// A migrated 1.x value of unknown type, read with 1.x's coercions.
  case legacyString = "g"
}

/// One stored value. Scalars are kept in their Dart `toString()` form in
/// `value`; string lists in `list`.
public struct StoredValue: Equatable {
  public let type: ValueType
  public let value: String?
  public let list: [String]?
  public let revision: Int64

  init(type: ValueType, value: String?, list: [String]?, revision: Int64) {
    self.type = type
    self.value = value
    self.list = list
    self.revision = revision
  }

  public static func string(_ v: String) -> StoredValue {
    StoredValue(type: .string, value: v, list: nil, revision: 0)
  }

  public static func integer(_ v: Int64) -> StoredValue {
    StoredValue(type: .integer, value: String(v), list: nil, revision: 0)
  }

  public static func boolean(_ v: Bool) -> StoredValue {
    StoredValue(type: .boolean, value: v ? "true" : "false", list: nil, revision: 0)
  }

  public static func legacyString(_ v: String) -> StoredValue {
    StoredValue(type: .legacyString, value: v, list: nil, revision: 0)
  }

  public static func stringList(_ v: [String]) -> StoredValue {
    StoredValue(type: .stringList, value: nil, list: v, revision: 0)
  }

  /// Non-finite values use Dart's spellings so Dart's `double.parse` accepts
  /// them; finite values use Swift's formatting, which Dart also parses.
  public static func decimal(_ v: Double) -> StoredValue {
    let text: String
    if v.isNaN {
      text = "NaN"
    } else if v.isInfinite {
      text = v > 0 ? "Infinity" : "-Infinity"
    } else {
      text = v.description
    }
    return StoredValue(type: .decimal, value: text, list: nil, revision: 0)
  }

  func with(revision: Int64) -> StoredValue {
    StoredValue(type: type, value: value, list: list, revision: revision)
  }

  /// Same type and value, ignoring revision. Decimals compare by value, since
  /// the three implementations format some doubles differently.
  func sameContent(_ other: StoredValue?) -> Bool {
    guard let other = other, other.type == type else { return false }
    if type == .decimal {
      guard let a = value.flatMap(Double.init), let b = other.value.flatMap(Double.init) else {
        return false
      }
      return a.bitPattern == b.bitPattern
    }
    return value == other.value && list == other.list
  }
}

/// Plaintext inside an envelope: UTF-8 JSON of the form
/// `{"v":1,"e":{"<key>":{"t":"s","v":"...","r":3}}}`, the same codec as
/// `PayloadCodec` in Dart and `Payload` on Android. Unknown versions and types
/// are refused, never skipped.
/// A decoded payload: entries plus change history for reconciliation.
struct PayloadContents {
  var entries: [String: StoredValue]
  /// Removed keys and the revision that removed them, newer than `horizon`.
  var tombstones: [String: Int64] = [:]
  /// History before this revision is gone.
  var horizon: Int64 = 0
  /// Completed migrations: source name to migration id.
  var migrations: [String: String] = [:]
}

enum Payload {
  static let version = 1

  /// `x` (tombstones) and `h` (horizon) are optional fields that older
  /// readers ignore.
  static func encode(_ contents: PayloadContents) throws -> Data {
    let base = try encode(contents.entries)
    guard var root = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any] else {
      throw EspError.io("payload could not be encoded")
    }
    if !contents.tombstones.isEmpty {
      root["x"] = contents.tombstones.mapValues { NSNumber(value: $0) }
    }
    if contents.horizon > 0 { root["h"] = NSNumber(value: contents.horizon) }
    if !contents.migrations.isEmpty { root["m"] = contents.migrations }
    do {
      return try JSONSerialization.data(withJSONObject: root, options: [])
    } catch {
      throw EspError.io("payload could not be encoded")
    }
  }

  static func decodeContents(_ data: Data) throws -> PayloadContents {
    let entries = try decode(data)
    let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    var tombstones: [String: Int64] = [:]
    if let x = root["x"] as? [String: Any] {
      for (key, value) in x {
        guard let n = value as? NSNumber, !isBool(n) else {
          throw EspError.corrupted("malformed tombstone")
        }
        tombstones[key] = n.int64Value
      }
    }
    let horizon = (root["h"] as? NSNumber)?.int64Value ?? 0
    var migrations: [String: String] = [:]
    if let m = root["m"] as? [String: Any] {
      for (source, id) in m {
        guard let id = id as? String else { throw EspError.corrupted("malformed migration record") }
        migrations[source] = id
      }
    }
    return PayloadContents(
      entries: entries, tombstones: tombstones, horizon: horizon, migrations: migrations)
  }

  static func encode(_ entries: [String: StoredValue]) throws -> Data {
    var e: [String: Any] = [:]
    for (key, entry) in entries {
      e[key] = [
        "t": entry.type.rawValue,
        "v": entry.list.map { $0 as Any } ?? (entry.value ?? "") as Any,
        "r": NSNumber(value: entry.revision),
      ]
    }
    do {
      return try JSONSerialization.data(withJSONObject: ["v": version, "e": e], options: [])
    } catch {
      throw EspError.io("payload could not be encoded")
    }
  }

  static func decode(_ data: Data) throws -> [String: StoredValue] {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw EspError.corrupted("payload is not a JSON object")
    }
    guard let v = root["v"] as? NSNumber, !isBool(v), v.intValue == version else {
      throw EspError.format("payload version \(String(describing: root["v"])) is not supported by this release")
    }
    guard let e = root["e"] as? [String: Any] else {
      throw EspError.corrupted("payload has no entries")
    }
    var result: [String: StoredValue] = [:]
    for (key, raw) in e {
      guard let item = raw as? [String: Any], let tag = item["t"] as? String,
        let r = item["r"] as? NSNumber, !isBool(r)
      else { throw EspError.corrupted("malformed entry") }
      guard let type = ValueType(rawValue: tag) else {
        throw EspError.format("unknown value type \"\(tag)\"")
      }
      if type == .stringList {
        guard let list = item["v"] as? [Any], let strings = list as? [String],
          strings.count == list.count
        else { throw EspError.corrupted("malformed list entry") }
        result[key] = StoredValue(type: type, value: nil, list: strings, revision: r.int64Value)
      } else {
        guard let value = item["v"] as? String else { throw EspError.corrupted("malformed entry") }
        result[key] = StoredValue(type: type, value: value, list: nil, revision: r.int64Value)
      }
    }
    return result
  }

  private static func isBool(_ n: NSNumber) -> Bool {
    CFGetTypeID(n) == CFBooleanGetTypeID()
  }
}

/// SHA-256 of a value's canonical form, identical in Dart, Kotlin and Swift:
/// the UTF-8 type tag, a 0 byte, then the UTF-8 scalar, or for a list each
/// item as a 4-byte big-endian length and its UTF-8 bytes. Lower-case hex.
@available(iOS 13.0, *)
enum ValueDigest {
  static func of(_ value: StoredValue) -> String {
    var data = Data(value.type.rawValue.utf8)
    data.append(0)
    if let list = value.list {
      for item in list {
        let bytes = Data(item.utf8)
        var length = UInt32(bytes.count).bigEndian
        data.append(Data(bytes: &length, count: 4))
        data.append(bytes)
      }
    } else {
      data.append(Data((value.value ?? "").utf8))
    }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
