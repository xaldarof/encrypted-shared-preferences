import Foundation

/// A committed change. Never carries values.
public struct EspEvent: Equatable {
  public enum Kind: Equatable {
    case created, updated, removed, cleared, reset, keyRotated, migrationCompleted
  }

  public let storeName: String
  public let key: String?
  public let kind: Kind
  public let revision: Int64
  public let origin: String?
}

/// One change reported by `EspStore.changesSince`.
public struct Change: Equatable {
  public let key: String
  public let kind: EspEvent.Kind
  public let revision: Int64
}

/// What changed after a revision. When `complete` is false, history was
/// trimmed (or the store was reset) and the caller must reload everything.
public struct Changes: Equatable {
  public let revision: Int64
  public let complete: Bool
  public let changes: [Change]
}

/// The outcome of `EspStore.rotateKey`.
public struct RotationResult: Equatable {
  public let revision: Int64
  public let keyVersion: UInt32
}

/// How a migration treats keys that already exist in the target store.
public enum ConflictPolicy: Equatable { case fail, keepTarget, overwrite }

/// A migration into this store. `digests` hold `ValueDigest` of every entry
/// as the source read it; the staged result must match them before it commits.
public struct MigrationRequest {
  public let id: String
  public let source: String
  public let entries: [(String, StoredValue)]
  public let digests: [String: String]
  public let policy: ConflictPolicy
  public let force: Bool
}

public struct MigrationOutcome: Equatable {
  public let revision: Int64
  public let migratedKeys: [String]
  public let skippedKeys: [String]
  public let alreadyMigrated: Bool
}

/// Thrown by the crash-injection hook in tests.
struct SimulatedCrash: Error { let step: String }

/// The outcome of a write; unchanged keys are in neither list.
public struct WriteResult: Equatable {
  public let revision: Int64
  public let changedKeys: [String]
  public let createdKeys: [String]
}

/// The native encrypted store: the single source of truth that every Flutter
/// engine and native app code read and write.
///
/// All entries are held decrypted in memory and persisted as one ciphertext
/// format v2 envelope in `<store>.esp2` under Application Support, written
/// atomically on every commit with Data Protection until first unlock. The
/// data key is a Keychain item (`DataKeyStore`). Commits are serialised by a
/// per-store lock and each increases the revision by one. Listeners run while
/// the lock is held, in revision order, and must only hand events off.
@available(iOS 13.0, *)
public final class EspStore {
  public static let defaultStore = "default"
  public static let nativeOrigin = "native"
  /// Removals remembered for reconciliation; older ones move the horizon.
  static let maxTombstones = 1024

  public let name: String
  public let accessibility: KeyAccessibility
  private let directory: URL
  private let dataURL: URL
  private let keys: DataKeyStore
  private let lock = NSLock()

  private var opened = false
  private var dataKey = Data()
  private var keyVersion: UInt32 = 1
  private var migrations: [String: String] = [:]

  /// Test hook: throws `SimulatedCrash` after the named step ("rotate:2").
  var crashAfter: String?

  private func step(_ name: String) throws {
    if crashAfter == name { throw SimulatedCrash(step: name) }
  }
  private var revision: Int64 = 0
  private var entries: [String: StoredValue] = [:]
  private var tombstones: [String: Int64] = [:]
  private var horizon: Int64 = 0
  private var startRevision: Int64 = 0

  /// For tests and advanced use; app code should use `shared(_:)`.
  public init(name: String, directory: URL, keys: DataKeyStore, accessibility: KeyAccessibility) {
    self.name = name
    self.directory = directory
    self.dataURL = directory.appendingPathComponent("\(name).esp2")
    self.keys = keys
    self.accessibility = accessibility
  }

  private func locked<T>(_ body: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try body()
  }

  /// Opens the store if needed, applying the key-state rules:
  ///
  /// - no data file: any stale key (the Keychain outlives an app reinstall)
  ///   is discarded, and a new key and empty store are created;
  /// - data file with a missing key: `keyUnavailable`, the file is kept, and
  ///   only `reset` leaves this state;
  /// - before the first unlock: `locked`, which is retryable;
  /// - data that fails authentication: `corrupted`, file kept.
  public func open() throws { try locked { try ensureOpen() } }

  private func ensureOpen() throws {
    if opened { return }
    try prepareDirectory()
    AtomicFiles.discardStaged(dataURL)
    if let bytes = try AtomicFiles.read(dataURL) {
      let header = try Envelope.readHeader(bytes)
      let key = try keys.read(version: header.keyVersion)
      let decoded = try Envelope.open(bytes, storeName: name) { _ in key }
      dataKey = key
      keyVersion = header.keyVersion
      revision = Int64(decoded.header.revision)
      let contents = try Payload.decodeContents(decoded.plaintext)
      entries = contents.entries
      tombstones = contents.tombstones
      horizon = contents.horizon
      migrations = contents.migrations
      try recoverKeys(inUse: header.keyVersion)
      try keys.update(accessibility: accessibility)
    } else {
      try keys.deleteAll()
      keyVersion = 1
      migrations = [:]
      dataKey = try keys.create(version: keyVersion, state: .active)
      // Continue after a reset's last revision so observers never see the
      // revision go backwards.
      revision = startRevision
      horizon = startRevision
      entries = [:]
      tombstones = [:]
      try persist(entries, tombstones, at: revision, horizon: horizon)
    }
    opened = true
  }

  private func prepareDirectory() throws {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      // Data whose key never leaves the device must not be restored without
      // it. The flag is set on the directory: atomic writes replace the file.
      var values = URLResourceValues()
      values.isExcludedFromBackup = !accessibility.leavesDevice
      var url = directory
      try url.setResourceValues(values)
    } catch {
      throw EspError.io("cannot prepare the storage directory")
    }
  }

  public func currentRevision() throws -> Int64 { try locked { try ensureOpen(); return revision } }

  public func snapshot() throws -> (revision: Int64, entries: [String: StoredValue]) {
    try locked { try ensureOpen(); return (revision, entries) }
  }

  public func value(forKey key: String) throws -> StoredValue? {
    try locked { try ensureOpen(); return entries[key] }
  }

  public func allKeys() throws -> [String] { try locked { try ensureOpen(); return Array(entries.keys) } }

  public var isHardwareBacked: Bool? { keys.isHardwareBacked }

  /// Writes [values] in one commit. Values equal to the stored ones are
  /// skipped; if nothing changes, nothing is written and no event is sent.
  @discardableResult
  public func putAll(_ values: [(String, StoredValue)], origin: String?) throws -> WriteResult {
    try locked {
      try ensureOpen()
      var changed: [(String, StoredValue)] = []
      for (key, value) in values where !value.sameContent(entries[key]) {
        changed.removeAll { $0.0 == key }
        changed.append((key, value))
      }
      if changed.isEmpty { return WriteResult(revision: revision, changedKeys: [], createdKeys: []) }
      let next = revision + 1
      let created = changed.map { $0.0 }.filter { entries[$0] == nil }
      var updated = entries
      for (key, value) in changed { updated[key] = value.with(revision: next) }
      var nextTombstones = tombstones
      for (key, _) in changed { nextTombstones.removeValue(forKey: key) }
      try commit(updated, nextTombstones, at: next)
      for (key, _) in changed {
        dispatch(EspEvent(storeName: name, key: key, kind: created.contains(key) ? .created : .updated,
                          revision: next, origin: origin))
      }
      return WriteResult(revision: next, changedKeys: changed.map { $0.0 }, createdKeys: created)
    }
  }

  /// Removes [keys] in one commit, skipping keys that do not exist. With
  /// [clear], removes every key and also sends a store-wide cleared event.
  @discardableResult
  public func removeAll(_ keys: [String], clear: Bool, origin: String?) throws -> WriteResult {
    try locked {
      try ensureOpen()
      var removed = clear ? Array(entries.keys) : keys.filter { entries[$0] != nil }
      removed = removed.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
      if removed.isEmpty && !clear {
        return WriteResult(revision: revision, changedKeys: [], createdKeys: [])
      }
      let next = revision + 1
      var remaining = entries
      var nextTombstones = tombstones
      for key in removed {
        remaining.removeValue(forKey: key)
        nextTombstones[key] = next
      }
      try commit(remaining, nextTombstones, at: next)
      for key in removed {
        dispatch(EspEvent(storeName: name, key: key, kind: .removed, revision: next, origin: origin))
      }
      if clear {
        dispatch(EspEvent(storeName: name, key: nil, kind: .cleared, revision: next, origin: origin))
      }
      return WriteResult(revision: next, changedKeys: removed, createdKeys: [])
    }
  }

  /// Deletes the data file and the key, then starts an empty store with a new
  /// key. The only way out of `keyUnavailable`.
  public func reset(origin: String?) throws {
    try locked {
      // The header is not encrypted, so the last revision is readable even
      // when the key is lost.
      var last = revision
      if let bytes = try? AtomicFiles.read(dataURL), let header = try? Envelope.readHeader(bytes) {
        last = Int64(header.revision)
      }
      try AtomicFiles.delete(dataURL)
      try keys.deleteAll()
      opened = false
      startRevision = last + 1
      defer { startRevision = 0 }
      try ensureOpen()
      dispatch(EspEvent(storeName: name, key: nil, kind: .reset, revision: revision, origin: origin))
    }
  }

  /// Changes committed after [sinceRevision], oldest first. Existing keys
  /// are reported as updated; removed keys come from tombstones. Incomplete
  /// when [sinceRevision] is older than the trimmed history, or newer than
  /// the store (it was reset or replaced).
  public func changesSince(_ sinceRevision: Int64) throws -> Changes {
    try locked {
      try ensureOpen()
      if sinceRevision < horizon || sinceRevision > revision {
        return Changes(revision: revision, complete: false, changes: [])
      }
      var changes: [Change] = []
      for (key, value) in entries where value.revision > sinceRevision {
        changes.append(Change(key: key, kind: .updated, revision: value.revision))
      }
      for (key, removedAt) in tombstones where removedAt > sinceRevision {
        changes.append(Change(key: key, kind: .removed, revision: removedAt))
      }
      changes.sort { ($0.revision, $0.key) < ($1.revision, $1.key) }
      return Changes(revision: revision, complete: true, changes: changes)
    }
  }

  private func commit(
    _ next: [String: StoredValue], _ nextTombstones: [String: Int64], at nextRevision: Int64
  ) throws {
    var kept = nextTombstones
    var nextHorizon = horizon
    if kept.count > Self.maxTombstones {
      let sorted = kept.sorted { $0.value < $1.value }
      let dropped = sorted.prefix(kept.count - Self.maxTombstones)
      nextHorizon = max(nextHorizon, dropped.last!.value)
      kept = Dictionary(uniqueKeysWithValues: sorted.dropFirst(dropped.count).map { ($0.key, $0.value) })
    }
    try persist(next, kept, at: nextRevision, horizon: nextHorizon)
    entries = next
    tombstones = kept
    horizon = nextHorizon
    revision = nextRevision
  }

  private func persist(
    _ values: [String: StoredValue], _ removed: [String: Int64], at atRevision: Int64,
    horizon atHorizon: Int64
  ) throws {
    let plaintext = try Payload.encode(
      PayloadContents(entries: values, tombstones: removed, horizon: atHorizon, migrations: migrations))
    let sealed = try Envelope.seal(
      key: dataKey, keyVersion: keyVersion, revision: UInt64(atRevision), storeName: name,
      plaintext: plaintext)
    try AtomicFiles.write(dataURL, sealed)
  }

  /// Finishes or undoes an interrupted rotation, now that the data file was
  /// read with key [inUse] (see the Android `EspStore.recoverKeyRing` table):
  /// keys other than [inUse] are deleted, and [inUse] becomes active. A key
  /// is deleted only after data under its successor has been read back.
  private func recoverKeys(inUse: UInt32) throws {
    let versions = try keys.versions()
    for (version, _) in versions where version != inUse { try keys.delete(version: version) }
    if versions[inUse] != .active { try keys.setState(.active, version: inUse) }
  }

  /// Re-encrypts the store under a new data key, then retires the old one.
  /// Readable at every point of failure: see `recoverKeys`.
  @discardableResult
  public func rotateKey(origin: String?) throws -> RotationResult {
    try locked {
      try ensureOpen()
      let oldVersion = keyVersion
      let newVersion = (try keys.versions().keys.max() ?? oldVersion) + 1
      let newKey = try keys.create(version: newVersion, state: .pending)
      try step("rotate:1")
      let next = revision + 1
      let plaintext = try Payload.encode(
        PayloadContents(entries: entries, tombstones: tombstones, horizon: horizon, migrations: migrations))
      let sealed = try Envelope.seal(
        key: newKey, keyVersion: newVersion, revision: UInt64(next), storeName: name,
        plaintext: plaintext)
      let staged = try AtomicFiles.writeStaged(dataURL, sealed)
      let check = try Envelope.open(try Data(contentsOf: staged), storeName: name) { _ in newKey }
      guard check.plaintext == plaintext else {
        try? FileManager.default.removeItem(at: staged)
        try? keys.delete(version: newVersion)
        throw EspError.verificationFailed("re-encrypted store did not read back")
      }
      try step("rotate:2")
      try AtomicFiles.commitStaged(staged, dataURL)
      dataKey = newKey
      keyVersion = newVersion
      revision = next
      dispatch(EspEvent(storeName: name, key: nil, kind: .keyRotated, revision: next, origin: origin))
      try step("rotate:3")
      try keys.setState(.active, version: newVersion)
      try keys.setState(.retired, version: oldVersion)
      try step("rotate:4")
      try keys.delete(version: oldVersion)
      return RotationResult(revision: next, keyVersion: newVersion)
    }
  }

  /// Imports [request] in one verified commit: the merged store is staged,
  /// decrypted again, each migrated value compared with the source's digest,
  /// and only then renamed into place, with the migration recorded in the
  /// same write. A crash at any point leaves the target as it was.
  public func migrate(_ request: MigrationRequest, origin: String?) throws -> MigrationOutcome {
    try locked {
      try ensureOpen()
      if migrations[request.source] != nil && !request.force {
        return MigrationOutcome(
          revision: revision, migratedKeys: [], skippedKeys: [], alreadyMigrated: true)
      }
      guard Set(request.digests.keys) == Set(request.entries.map { $0.0 }) else {
        throw EspError.verificationFailed("digests do not cover the migrated entries")
      }
      if request.policy == .fail && !entries.isEmpty {
        throw EspError.conflict("the target store already holds \(entries.count) entries")
      }
      let next = revision + 1
      var merged = entries
      var migrated: [String] = []
      var skipped: [String] = []
      for (key, value) in request.entries {
        if entries[key] != nil && request.policy == .keepTarget {
          skipped.append(key)
        } else {
          merged[key] = value.with(revision: next)
          migrated.append(key)
        }
      }
      var nextMigrations = migrations
      nextMigrations[request.source] = request.id
      var nextTombstones = tombstones
      for key in migrated { nextTombstones.removeValue(forKey: key) }
      let plaintext = try Payload.encode(
        PayloadContents(
          entries: merged, tombstones: nextTombstones, horizon: horizon, migrations: nextMigrations))
      let staged = try AtomicFiles.writeStaged(
        dataURL,
        try Envelope.seal(
          key: dataKey, keyVersion: keyVersion, revision: UInt64(next), storeName: name,
          plaintext: plaintext))
      try step("migrate:1")
      let readBack = try Payload.decodeContents(
        try Envelope.open(try Data(contentsOf: staged), storeName: name) { _ in dataKey }.plaintext)
      for key in migrated {
        guard let value = readBack.entries[key], ValueDigest.of(value) == request.digests[key] else {
          try? FileManager.default.removeItem(at: staged)
          throw EspError.verificationFailed("migrated value did not verify")
        }
      }
      try step("migrate:2")
      try AtomicFiles.commitStaged(staged, dataURL)
      let existed = entries
      entries = merged
      tombstones = nextTombstones
      migrations = nextMigrations
      revision = next
      for key in migrated {
        dispatch(EspEvent(storeName: name, key: key, kind: existed[key] == nil ? .created : .updated,
                          revision: next, origin: origin))
      }
      dispatch(EspEvent(storeName: name, key: nil, kind: .migrationCompleted, revision: next, origin: origin))
      return MigrationOutcome(
        revision: next, migratedKeys: migrated, skippedKeys: skipped, alreadyMigrated: false)
    }
  }

  /// The data-key version currently in use.
  public func currentKeyVersion() throws -> UInt32 { try locked { try ensureOpen(); return keyVersion } }

  private func dispatch(_ event: EspEvent) {
    for listener in EspStore.listenerSnapshot() { listener(event) }
  }

  // MARK: - Convenience API for native app code (origin "native")

  // Values migrated from 1.x without a type hint (legacyString) are read with
  // 1.x's coercions, as the Dart facades do.
  private func scalar(_ key: String, _ type: ValueType) throws -> String? {
    try value(forKey: key).flatMap { $0.type == type || $0.type == .legacyString ? $0.value : nil }
  }

  public func string(forKey key: String) throws -> String? { try scalar(key, .string) }

  public func integer(forKey key: String) throws -> Int64? {
    try scalar(key, .integer).flatMap { Int64($0) }
  }

  public func double(forKey key: String) throws -> Double? {
    try scalar(key, .decimal).flatMap { Double($0) }
  }

  public func bool(forKey key: String) throws -> Bool? {
    try scalar(key, .boolean).map { $0 == "true" }
  }

  public func stringList(forKey key: String) throws -> [String]? {
    try value(forKey: key).flatMap { $0.type == .stringList ? $0.list : nil }
  }

  @discardableResult
  public func set(_ value: StoredValue, forKey key: String) throws -> WriteResult {
    try putAll([(key, value)], origin: Self.nativeOrigin)
  }

  @discardableResult
  public func remove(_ key: String) throws -> WriteResult {
    try removeAll([key], clear: false, origin: Self.nativeOrigin)
  }

  @discardableResult
  public func clear() throws -> WriteResult {
    try removeAll([], clear: true, origin: Self.nativeOrigin)
  }

  // MARK: - Registry and listeners

  private static let registryLock = NSLock()
  private static var stores: [String: EspStore] = [:]
  private static var listeners: [UUID: (EspEvent) -> Void] = [:]

  /// The process-wide store named [name], shared with every Flutter engine.
  /// [accessibility] is fixed by the first call in a process; a later call
  /// asking for a different one throws `invalidArgument`.
  public static func shared(
    _ name: String = defaultStore,
    accessibility: KeyAccessibility = .afterFirstUnlockThisDeviceOnly
  ) throws -> EspStore {
    registryLock.lock()
    defer { registryLock.unlock() }
    if let existing = stores[name] {
      guard existing.accessibility == accessibility else {
        throw EspError.invalidArgument(
          "store \"\(name)\" is already open with a different Keychain accessibility")
      }
      return existing
    }
    guard
      let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first
    else { throw EspError.io("Application Support is unavailable") }
    let store = EspStore(
      name: name, directory: support.appendingPathComponent("encrypt_shared_preferences"),
      keys: KeychainDataKeyStore(storeName: name, accessibility: accessibility),
      accessibility: accessibility)
    stores[name] = store
    return store
  }

  /// The store named [name] if this process has already created it.
  public static func opened(_ name: String) -> EspStore? {
    registryLock.lock()
    defer { registryLock.unlock() }
    return stores[name]
  }

  /// Receives events from every store in this process.
  @discardableResult
  public static func addListener(_ listener: @escaping (EspEvent) -> Void) -> UUID {
    registryLock.lock()
    defer { registryLock.unlock() }
    let id = UUID()
    listeners[id] = listener
    return id
  }

  public static func removeListener(_ id: UUID) {
    registryLock.lock()
    defer { registryLock.unlock() }
    listeners.removeValue(forKey: id)
  }

  private static func listenerSnapshot() -> [(EspEvent) -> Void] {
    registryLock.lock()
    defer { registryLock.unlock() }
    return Array(listeners.values)
  }
}
