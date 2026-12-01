import Flutter
import UIKit

/// Connects one Flutter engine to the process-wide `EspStore`s. Holds no
/// storage or crypto logic: it converts messages and forwards events. Host
/// calls run on a serial background queue (see the Pigeon schema).
public class EncryptSharedPreferencesPlugin: NSObject, FlutterPlugin, EspHostApi {
  private var messenger: FlutterBinaryMessenger?
  private let events = EventForwarder()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = EncryptSharedPreferencesPlugin()
    instance.messenger = registrar.messenger()
    EspHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: instance)
    StorageEventsStreamHandler.register(with: registrar.messenger(), streamHandler: instance.events)
    registrar.publish(instance)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    events.stop()
    EspHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
  }

  private static let unsupported =
    "iOS \(UIDevice.current.systemVersion); the native backend needs iOS 13"

  @available(iOS 13.0, *)
  private func store(_ name: String, _ options: NativeOpenOptions? = nil) throws -> EspStore {
    guard let options = options else {
      // Calls after `open` reuse the store with whatever options it has.
      return try EspStore.opened(name) ?? EspStore.shared(name)
    }
    let accessibility: KeyAccessibility =
      options.accessibility == .afterFirstUnlock ? .afterFirstUnlock : .afterFirstUnlockThisDeviceOnly
    return try EspStore.shared(name, accessibility: accessibility)
  }

  /// Runs [body] on iOS 13+, mapping store errors to Pigeon errors.
  private func call<T>(_ body: () throws -> T) throws -> T {
    guard #available(iOS 13.0, *) else {
      throw EspFlutterError(code: "unavailable", message: Self.unsupported, details: nil)
    }
    do {
      return try body()
    } catch let error as EspError {
      throw EspFlutterError(code: error.code, message: error.message, details: nil)
    }
  }

  func capabilities(storeName: String) throws -> NativeCapabilities {
    let version = UIDevice.current.systemVersion
    guard #available(iOS 13.0, *) else {
      return NativeCapabilities(
        available: false, platformVersion: version, unavailableReason: Self.unsupported)
    }
    return NativeCapabilities(
      available: true, platformVersion: version,
      hardwareBackedKey: (try? store(storeName))?.isHardwareBacked)
  }

  func open(storeName: String, options: NativeOpenOptions) throws -> NativeSnapshot {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      let snapshot = try store(storeName, options).snapshot()
      return NativeSnapshot(
        revision: snapshot.revision,
        entries: snapshot.entries.map { $0.value.toEntry(key: $0.key) })
    }
  }

  func get(storeName: String, key: String) throws -> NativeEntry? {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      return try store(storeName).value(forKey: key)?.toEntry(key: key)
    }
  }

  func keys(storeName: String) throws -> [String] {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      return try store(storeName).allKeys()
    }
  }

  func putAll(storeName: String, entries: [NativeEntry], origin: String) throws -> NativeWriteResult {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      let values = try entries.map { ($0.key, try $0.toStoredValue()) }
      return try store(storeName).putAll(values, origin: origin).toMessage()
    }
  }

  func removeAll(storeName: String, keys: [String], clear: Bool, origin: String) throws
    -> NativeWriteResult
  {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      return try store(storeName).removeAll(keys, clear: clear, origin: origin).toMessage()
    }
  }

  func changesSince(storeName: String, sinceRevision: Int64) throws -> NativeChanges {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      let result = try store(storeName).changesSince(sinceRevision)
      return NativeChanges(
        revision: result.revision, complete: result.complete,
        changes: result.changes.map {
          NativeChange(key: $0.key, type: $0.kind == .removed ? .removed : .updated, revision: $0.revision)
        })
    }
  }

  func rotateKey(storeName: String, origin: String) throws -> NativeRotationResult {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      let result = try store(storeName).rotateKey(origin: origin)
      return NativeRotationResult(revision: result.revision, keyVersion: Int64(result.keyVersion))
    }
  }

  func migrate(storeName: String, request: NativeMigrationRequest, origin: String) throws
    -> NativeMigrationResult
  {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      let policy: ConflictPolicy
      switch request.policy {
      case .fail: policy = .fail
      case .keepTarget: policy = .keepTarget
      case .overwrite: policy = .overwrite
      }
      let outcome = try store(storeName).migrate(
        MigrationRequest(
          id: request.id, source: request.source,
          entries: try request.entries.map { ($0.key, try $0.toStoredValue()) },
          digests: request.digests, policy: policy, force: request.force),
        origin: origin)
      return NativeMigrationResult(
        revision: outcome.revision, migratedKeys: outcome.migratedKeys,
        skippedKeys: outcome.skippedKeys, alreadyMigrated: outcome.alreadyMigrated)
    }
  }

  func reset(storeName: String, origin: String) throws {
    try call {
      guard #available(iOS 13.0, *) else { fatalError() }
      try store(storeName).reset(origin: origin)
    }
  }
}

/// Forwards store events to this engine's event channel on the main thread.
private final class EventForwarder: StorageEventsStreamHandler {
  private var sink: PigeonEventSink<NativeEvent>?
  private var listener: UUID?

  override func onListen(withArguments arguments: Any?, sink: PigeonEventSink<NativeEvent>) {
    self.sink = sink
    guard #available(iOS 13.0, *), listener == nil else { return }
    listener = EspStore.addListener { [weak self] event in
      let message = event.toMessage()
      DispatchQueue.main.async { self?.sink?.success(message) }
    }
  }

  override func onCancel(withArguments arguments: Any?) { stop() }

  func stop() {
    if #available(iOS 13.0, *), let id = listener { EspStore.removeListener(id) }
    listener = nil
    sink = nil
  }
}

extension StoredValue {
  func toEntry(key: String) -> NativeEntry {
    let type: NativeValueType
    switch self.type {
    case .string: type = .string
    case .integer: type = .integer
    case .decimal: type = .decimal
    case .boolean: type = .boolean
    case .stringList: type = .stringList
    case .legacyString: type = .legacyString
    }
    return NativeEntry(key: key, type: type, value: value, listValue: list)
  }
}

extension NativeEntry {
  func toStoredValue() throws -> StoredValue {
    let valueType: ValueType
    switch type {
    case .string: valueType = .string
    case .integer: valueType = .integer
    case .decimal: valueType = .decimal
    case .boolean: valueType = .boolean
    case .stringList: valueType = .stringList
    case .legacyString: valueType = .legacyString
    }
    if valueType == .stringList {
      guard let list = listValue else { throw EspError.invalidArgument("list value missing") }
      return StoredValue(type: valueType, value: nil, list: list, revision: 0)
    }
    guard let value = value else { throw EspError.invalidArgument("value missing") }
    return StoredValue(type: valueType, value: value, list: nil, revision: 0)
  }
}

extension WriteResult {
  func toMessage() -> NativeWriteResult {
    NativeWriteResult(revision: revision, changedKeys: changedKeys, createdKeys: createdKeys)
  }
}

extension EspEvent {
  func toMessage() -> NativeEvent {
    let type: NativeEventType
    switch kind {
    case .created: type = .created
    case .updated: type = .updated
    case .removed: type = .removed
    case .cleared: type = .cleared
    case .reset: type = .reset
    case .keyRotated: type = .keyRotated
    case .migrationCompleted: type = .migrationCompleted
    }
    return NativeEvent(storeName: storeName, key: key, type: type, revision: revision, origin: origin)
  }
}
