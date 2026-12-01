import CryptoKit
import Foundation

/// Ciphertext format v2, byte-compatible with `lib/src/format/envelope_v2.dart`
/// and the Android `Envelope`.
///
///     offset bytes field
///      0     4     magic "ESP2"
///      4     1     format version (2)
///      5     1     algorithm id (1 = AES-256-GCM)
///      6     4     key version, uint32 big-endian
///     10     8     store revision, uint64 big-endian
///     18    12     nonce
///     30     n     ciphertext
///     30+n  16     GCM tag
///
/// The associated data is bytes 0-29 followed by the UTF-8 store name.
@available(iOS 13.0, *)
enum Envelope {
  static let magic: [UInt8] = [0x45, 0x53, 0x50, 0x32]
  static let formatVersion: UInt8 = 2
  static let algorithmAesGcm: UInt8 = 1
  static let nonceLength = 12
  static let tagLength = 16
  static let headerLength = 18 + nonceLength

  struct Header: Equatable {
    let keyVersion: UInt32
    let revision: UInt64
  }

  /// [nonceForTesting] fixes the nonce for cross-implementation tests only.
  static func seal(
    key: Data, keyVersion: UInt32, revision: UInt64, storeName: String, plaintext: Data,
    nonceForTesting: Data? = nil
  ) throws -> Data {
    var header = [UInt8]()
    header.reserveCapacity(headerLength)
    header += magic
    header += [formatVersion, algorithmAesGcm]
    header += bigEndian(UInt64(keyVersion), bytes: 4)
    header += bigEndian(revision, bytes: 8)
    let nonceBytes: Data
    if let fixed = nonceForTesting {
      nonceBytes = fixed
    } else {
      nonceBytes = Data(AES.GCM.Nonce())
    }
    guard nonceBytes.count == nonceLength else {
      throw EspError.invalidArgument("nonce must be \(nonceLength) bytes")
    }
    header += [UInt8](nonceBytes)
    do {
      let box = try AES.GCM.seal(
        plaintext, using: SymmetricKey(data: key), nonce: try AES.GCM.Nonce(data: nonceBytes),
        authenticating: aad(header, storeName))
      return Data(header) + box.ciphertext + box.tag
    } catch let error as EspError {
      throw error
    } catch {
      throw EspError.io("encryption failed")
    }
  }

  static func readHeader(_ data: Data) throws -> Header {
    let bytes = [UInt8](data)
    guard bytes.count >= headerLength else { throw EspError.corrupted("envelope is truncated") }
    guard Array(bytes[0..<4]) == magic else { throw EspError.format("not an ESP2 envelope") }
    guard bytes[4] == formatVersion else {
      throw EspError.format("format version \(bytes[4]) is not supported by this release")
    }
    guard bytes[5] == algorithmAesGcm else {
      throw EspError.format("algorithm \(bytes[5]) is not supported")
    }
    return Header(
      keyVersion: UInt32(readBigEndian(bytes, at: 6, count: 4)),
      revision: readBigEndian(bytes, at: 10, count: 8))
  }

  static func open(_ data: Data, storeName: String, keyFor: (UInt32) throws -> Data) throws
    -> (header: Header, plaintext: Data)
  {
    let header = try readHeader(data)
    let bytes = [UInt8](data)
    guard bytes.count >= headerLength + tagLength else {
      throw EspError.corrupted("envelope is truncated")
    }
    let key = try keyFor(header.keyVersion)
    do {
      let box = try AES.GCM.SealedBox(
        nonce: try AES.GCM.Nonce(data: bytes[18..<headerLength]),
        ciphertext: bytes[headerLength..<(bytes.count - tagLength)],
        tag: bytes[(bytes.count - tagLength)...])
      let plaintext = try AES.GCM.open(
        box, using: SymmetricKey(data: key),
        authenticating: aad(Array(bytes[0..<headerLength]), storeName))
      return (header, plaintext)
    } catch {
      throw EspError.corrupted("authentication failed: wrong key, wrong store or modified data")
    }
  }

  private static func aad(_ header: [UInt8], _ storeName: String) -> Data {
    Data(header) + Data(storeName.utf8)
  }

  private static func bigEndian(_ value: UInt64, bytes count: Int) -> [UInt8] {
    (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt64($0) * 8)) }
  }

  private static func readBigEndian(_ bytes: [UInt8], at offset: Int, count: Int) -> UInt64 {
    var value: UInt64 = 0
    for i in 0..<count { value = (value << 8) | UInt64(bytes[offset + i]) }
    return value
  }
}
