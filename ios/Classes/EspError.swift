import Foundation

/// Failures of the native store. `code` is sent to Dart unchanged and mapped
/// to a typed exception there. Messages never contain values or key material.
public enum EspError: Error, Equatable {
  /// Data exists but its key is missing. Data is kept.
  case keyUnavailable(String)
  /// Authentication failed or the file is malformed. Data is kept.
  case corrupted(String)
  /// Written by a newer format this release does not understand. Data is kept.
  case format(String)
  /// The backend cannot run on this device.
  case unavailable(String)
  /// The device has not been unlocked since it started; retry later.
  case locked(String)
  /// A file could not be read or written.
  case io(String)
  /// The call itself was invalid.
  case invalidArgument(String)
  /// A migration found data in the target and the policy forbids merging.
  case conflict(String)
  /// A staged write did not decrypt to what was meant to be written.
  case verificationFailed(String)

  public var code: String {
    switch self {
    case .keyUnavailable: return "key-unavailable"
    case .corrupted: return "corrupted"
    case .format: return "format"
    case .unavailable: return "unavailable"
    case .locked: return "locked"
    case .io: return "io"
    case .invalidArgument: return "invalid-argument"
    case .conflict: return "conflict"
    case .verificationFailed: return "verification-failed"
    }
  }

  public var message: String {
    switch self {
    case .keyUnavailable(let m), .corrupted(let m), .format(let m), .unavailable(let m),
      .locked(let m), .io(let m), .invalidArgument(let m), .conflict(let m),
      .verificationFailed(let m):
      return m
    }
  }
}
