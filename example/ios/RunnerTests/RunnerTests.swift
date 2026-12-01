import XCTest

@testable import encrypt_shared_preferences

/// Keys in memory, shared across instances like the real Keychain, so tests
/// can delete or replace them.
final class MemoryKeyStore: DataKeyStore {
  static var items: [UInt32: (key: Data, state: KeyState)] = [:]

  func versions() throws -> [UInt32: KeyState] { Self.items.mapValues { $0.state } }

  func create(version: UInt32, state: KeyState) throws -> Data {
    let key = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
    Self.items[version] = (key, state)
    return key
  }

  func read(version: UInt32) throws -> Data {
    guard let item = Self.items[version] else { throw EspError.keyUnavailable("missing") }
    return item.key
  }

  func setState(_ state: KeyState, version: UInt32) throws { Self.items[version]?.state = state }
  func delete(version: UInt32) throws { Self.items.removeValue(forKey: version) }
  func deleteAll() throws { Self.items.removeAll() }
  func update(accessibility: KeyAccessibility) throws {}
  var isHardwareBacked: Bool? { false }
}

@available(iOS 13.0, *)
final class EnvelopeTests: XCTestCase {
  // Produced by lib/src/format with key 00..1f and nonce 00..0b (see
  // android/src/test/.../EnvelopeTest.kt for the same fixture).
  static let dartPayload =
    #"{"v":1,"e":{"token":{"t":"s","v":"a/b \"q\" ü","r":3},"count":{"t":"i","v":"42","r":4},"#
    + #""ratio":{"t":"d","v":"1.5","r":5},"flag":{"t":"b","v":"true","r":5},"tags":{"t":"l","v":["x",""],"r":5}}}"#
  static let dartEnvelope =
    "455350320201000000010000000000000005000102030405060708090a0b3c20a039ffd4ee39e863adf093"
    + "9d1706e6b8a50e8b592b5e024596a7314b76903b32cfd3cde14eba05f85dcd4b3b0a14cc2b42b769ab8ff8"
    + "5cf85f776cc1cf95d248e440f1b8044d3e228854cdbb3cca14a8bb404c572e44df8fffb8119f9bb7b0da2d"
    + "c49e63ac38b23e4890725710518f454e8991e71faf30d375abee87092c812922b296ede9312acd6ad71fe0"
    + "6eb6448186171933e168b66a955bd8a68889e0b5a46ecb8bee44850fffd6fdf6a481c6ecb200a78951e149"
    + "fdb2e54bf0ca8e6ef7dfaf1bbfa3d4ae196e7681029103e0"

  let key = Data((0..<32).map { UInt8($0) })
  let nonce = Data((0..<12).map { UInt8($0) })

  static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

  static func data(_ hex: String) -> Data {
    var bytes = [UInt8]()
    var index = hex.startIndex
    while index < hex.endIndex {
      let next = hex.index(index, offsetBy: 2)
      bytes.append(UInt8(hex[index..<next], radix: 16)!)
      index = next
    }
    return Data(bytes)
  }

  func testSealMatchesDartByteForByte() throws {
    let sealed = try Envelope.seal(
      key: key, keyVersion: 1, revision: 5, storeName: "default",
      plaintext: Data(Self.dartPayload.utf8), nonceForTesting: nonce)
    XCTAssertEqual(Self.hex(sealed), Self.dartEnvelope)
  }

  func testOpensDartEnvelopeAndDecodesPayload() throws {
    let opened = try Envelope.open(Self.data(Self.dartEnvelope), storeName: "default") { _ in key }
    XCTAssertEqual(opened.header, Envelope.Header(keyVersion: 1, revision: 5))
    let entries = try Payload.decode(opened.plaintext)
    XCTAssertEqual(entries["token"]?.value, "a/b \"q\" ü")
    XCTAssertEqual(entries["count"], StoredValue(type: .integer, value: "42", list: nil, revision: 4))
    XCTAssertEqual(entries["ratio"]?.value, "1.5")
    XCTAssertEqual(entries["flag"]?.value, "true")
    XCTAssertEqual(entries["tags"]?.list, ["x", ""])
  }

  func testAnyModifiedByteFails() throws {
    let data = Self.data(Self.dartEnvelope)
    for i in 6..<data.count {
      var copy = data
      copy[i] ^= 1
      XCTAssertThrowsError(try Envelope.open(copy, storeName: "default") { _ in key }, "byte \(i)") {
        XCTAssertEqual(($0 as? EspError)?.code, "corrupted")
      }
    }
  }

  func testWrongStoreAndNewerVersionAreRejected() throws {
    let data = Self.data(Self.dartEnvelope)
    XCTAssertThrowsError(try Envelope.open(data, storeName: "other") { _ in key }) {
      XCTAssertEqual(($0 as? EspError)?.code, "corrupted")
    }
    var newer = data
    newer[4] = 3
    XCTAssertThrowsError(try Envelope.open(newer, storeName: "default") { _ in key }) {
      XCTAssertEqual(($0 as? EspError)?.code, "format")
    }
  }

  func testPayloadRefusesUnknownTypesAndVersions() {
    XCTAssertThrowsError(try Payload.decode(Data(#"{"v":1,"e":{"k":{"t":"x","v":"1","r":1}}}"#.utf8))) {
      XCTAssertEqual(($0 as? EspError)?.code, "format")
    }
    XCTAssertThrowsError(try Payload.decode(Data(#"{"v":2,"e":{}}"#.utf8))) {
      XCTAssertEqual(($0 as? EspError)?.code, "format")
    }
    XCTAssertThrowsError(try Payload.decode(Data("nope".utf8))) {
      XCTAssertEqual(($0 as? EspError)?.code, "corrupted")
    }
  }

  func testPrintsSwiftPayloadForDartCrossCheck() throws {
    let payload = try Payload.encode([
      "path": StoredValue.string("a/b").with(revision: 1),
      "nan": StoredValue.decimal(.nan).with(revision: 2),
      "big": StoredValue.decimal(1e16).with(revision: 2),
    ])
    print("SWIFT_PAYLOAD " + String(decoding: payload, as: UTF8.self))
  }
}

@available(iOS 13.0, *)
final class EspStoreTests: XCTestCase {
  var dir: URL!
  var events: [EspEvent] = []
  var listener: UUID!

  override func setUp() {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    MemoryKeyStore.items.removeAll()
    events = []
    listener = EspStore.addListener { [weak self] in self?.events.append($0) }
  }

  override func tearDown() {
    EspStore.removeListener(listener)
    try? FileManager.default.removeItem(at: dir)
  }

  func store(_ name: String = "default") throws -> EspStore {
    let s = EspStore(
      name: name, directory: dir, keys: MemoryKeyStore(),
      accessibility: .afterFirstUnlockThisDeviceOnly)
    try s.open()
    return s
  }

  var dataURL: URL { dir.appendingPathComponent("default.esp2") }

  func testValuesPersistWithTypesAndNoPlaintext() throws {
    let s = try store()
    try s.set(.string("  "), forKey: "secret-name")
    try s.set(.integer(Int64.max), forKey: "i")
    try s.set(.decimal(0.1), forKey: "d")
    try s.set(.boolean(false), forKey: "b")
    try s.set(.stringList(["a", ""]), forKey: "l")
    let r = try store()
    XCTAssertEqual(try r.string(forKey: "secret-name"), "  ")
    XCTAssertEqual(try r.integer(forKey: "i"), Int64.max)
    XCTAssertEqual(try r.double(forKey: "d"), 0.1)
    XCTAssertEqual(try r.bool(forKey: "b"), false)
    XCTAssertEqual(try r.stringList(forKey: "l"), ["a", ""])
    XCTAssertNil(try r.string(forKey: "i"))
    XCTAssertEqual(try r.currentRevision(), 5)
    let raw = String(decoding: try Data(contentsOf: dataURL), as: UTF8.self)
    XCTAssertFalse(raw.contains("secret"))
  }

  func testUnchangedWritesCommitNothingAndEventsAreOrdered() throws {
    let s = try store()
    let first = try s.putAll([("a", .string("1")), ("b", .string("2"))], origin: "engine:1")
    XCTAssertEqual(first.revision, 1)
    XCTAssertEqual(first.createdKeys, ["a", "b"])
    XCTAssertEqual(try s.set(.string("1"), forKey: "a").revision, 1)
    try s.putAll([("a", .string("x"))], origin: "engine:2")
    try s.removeAll(["a", "missing"], clear: false, origin: "engine:1")
    try s.clear()
    XCTAssertEqual(events.map { "\($0.key ?? "-") \($0.kind) \($0.revision) \($0.origin ?? "")" }, [
      "a created 1 engine:1", "b created 1 engine:1", "a updated 2 engine:2",
      "a removed 3 engine:1", "b removed 4 native", "- cleared 4 native",
    ])
  }

  func testKeyLossKeepsDataAndResetRecovers() throws {
    try store().set(.string("v"), forKey: "k")
    let before = try Data(contentsOf: dataURL)
    MemoryKeyStore.items.removeAll()
    XCTAssertThrowsError(try store()) { XCTAssertEqual(($0 as? EspError)?.code, "key-unavailable") }
    XCTAssertEqual(try Data(contentsOf: dataURL), before)
    let s = EspStore(
      name: "default", directory: dir, keys: MemoryKeyStore(),
      accessibility: .afterFirstUnlockThisDeviceOnly)
    try s.reset(origin: "test")
    XCTAssertTrue(try s.allKeys().isEmpty)
    XCTAssertEqual(events.last?.kind, .reset)
  }

  func testCorruptedDataIsKept() throws {
    try store().set(.string("v"), forKey: "k")
    var bytes = try Data(contentsOf: dataURL)
    bytes[bytes.count - 1] ^= 1
    try bytes.write(to: dataURL)
    XCTAssertThrowsError(try store()) { XCTAssertEqual(($0 as? EspError)?.code, "corrupted") }
    XCTAssertEqual(try Data(contentsOf: dataURL), bytes)
  }

  func testStaleKeyWithoutDataIsReplaced() throws {
    try store().set(.string("v"), forKey: "k")
    let old = MemoryKeyStore.items[1]?.key
    try FileManager.default.removeItem(at: dataURL)
    let s = try store()
    XCTAssertTrue(try s.allKeys().isEmpty)
    XCTAssertNotEqual(MemoryKeyStore.items[1]?.key, old)
  }

  func testBackupExclusionFollowsAccessibility() throws {
    _ = try store()
    XCTAssertEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    let portable = EspStore(name: "p", directory: dir, keys: MemoryKeyStore(), accessibility: .afterFirstUnlock)
    try portable.open()
    XCTAssertEqual(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, false)
  }

  func testConcurrentWritersLoseNoUpdates() throws {
    let s = try store()
    DispatchQueue.concurrentPerform(iterations: 200) { i in
      _ = try? s.set(.integer(Int64(i)), forKey: "k\(i)")
    }
    let r = try store()
    XCTAssertEqual(try r.allKeys().count, 200)
    XCTAssertEqual(try r.currentRevision(), 200)
  }
}

/// Runs against the simulator's real Keychain.
@available(iOS 13.0, *)
final class KeychainTests: XCTestCase {
  let storeName = "xctest-\(UUID().uuidString.prefix(8))"
  var dir: URL!

  override func setUp() {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }

  override func tearDown() {
    try? KeychainDataKeyStore(storeName: storeName, accessibility: .afterFirstUnlockThisDeviceOnly).deleteAll()
    try? FileManager.default.removeItem(at: dir)
  }

  func testCreateReadUpdateDelete() throws {
    let keys = KeychainDataKeyStore(storeName: storeName, accessibility: .afterFirstUnlockThisDeviceOnly)
    XCTAssertTrue(try keys.versions().isEmpty)
    let key = try keys.create(version: 1, state: .active)
    _ = try keys.create(version: 2, state: .pending)
    XCTAssertEqual(try keys.versions(), [1: .active, 2: .pending])
    try keys.setState(.retired, version: 1)
    try keys.delete(version: 2)
    XCTAssertEqual(try keys.versions(), [1: .retired])
    XCTAssertEqual(key.count, 32)
    XCTAssertEqual(try keys.read(version: 1), key)
    try keys.update(accessibility: .afterFirstUnlock)
    XCTAssertEqual(try keys.read(version: 1), key)
    try keys.deleteAll()
    XCTAssertThrowsError(try keys.read(version: 1)) {
      XCTAssertEqual(($0 as? EspError)?.code, "key-unavailable")
    }
  }

  func testStoreWithRealKeychainPersistsAndDetectsKeyLoss() throws {
    func open() throws -> EspStore {
      let s = EspStore(
        name: storeName, directory: dir,
        keys: KeychainDataKeyStore(storeName: storeName, accessibility: .afterFirstUnlockThisDeviceOnly),
        accessibility: .afterFirstUnlockThisDeviceOnly)
      try s.open()
      return s
    }
    try open().set(.string("abc"), forKey: "token")
    XCTAssertEqual(try open().string(forKey: "token"), "abc")
    try KeychainDataKeyStore(storeName: storeName, accessibility: .afterFirstUnlockThisDeviceOnly).deleteAll()
    XCTAssertThrowsError(try open()) { XCTAssertEqual(($0 as? EspError)?.code, "key-unavailable") }
  }
}

@available(iOS 13.0, *)
final class ChangesSinceTests: XCTestCase {
  var dir: URL!

  override func setUp() {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    MemoryKeyStore.items.removeAll()
  }

  override func tearDown() { try? FileManager.default.removeItem(at: dir) }

  func store() throws -> EspStore {
    let s = EspStore(
      name: "default", directory: dir, keys: MemoryKeyStore(),
      accessibility: .afterFirstUnlockThisDeviceOnly)
    try s.open()
    return s
  }

  func testReportsUpdatesAndRemovalsOldestFirst() throws {
    let s = try store()
    try s.set(.string("1"), forKey: "a")
    try s.set(.string("1"), forKey: "b")
    try s.set(.string("2"), forKey: "a")
    try s.remove("b")
    try s.set(.string("1"), forKey: "c")
    let changes = try s.changesSince(2)
    XCTAssertTrue(changes.complete)
    XCTAssertEqual(changes.changes, [
      Change(key: "a", kind: .updated, revision: 3),
      Change(key: "b", kind: .removed, revision: 4),
      Change(key: "c", kind: .updated, revision: 5),
    ])
    XCTAssertEqual(try store().changesSince(0).changes.count, 3, "history survives reopening")
  }

  func testTrimmedHistoryIsIncomplete() throws {
    let s = try store()
    let keys = (0...(EspStore.maxTombstones + 10)).map { "k\($0)" }
    try s.putAll(keys.map { ($0, StoredValue.string("v")) }, origin: "o")
    for key in keys { try s.remove(key) }
    XCTAssertFalse(try s.changesSince(1).complete)
    XCTAssertEqual(try s.changesSince(try s.currentRevision() - 5).changes.count, 5)
  }

  func testResetKeepsRevisionsIncreasingAfterKeyLoss() throws {
    let s = try store()
    try s.set(.string("1"), forKey: "a")
    try s.set(.string("2"), forKey: "b")
    MemoryKeyStore.items.removeAll()
    let lost = EspStore(
      name: "default", directory: dir, keys: MemoryKeyStore(),
      accessibility: .afterFirstUnlockThisDeviceOnly)
    try lost.reset(origin: "test")
    XCTAssertEqual(try lost.currentRevision(), 3)
    XCTAssertFalse(try lost.changesSince(2).complete)
    XCTAssertTrue(try lost.changesSince(3).complete)
    XCTAssertFalse(try lost.changesSince(99).complete)
  }
}

@available(iOS 13.0, *)
final class RotationAndMigrationTests: XCTestCase {
  var dir: URL!

  override func setUp() {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    MemoryKeyStore.items.removeAll()
  }

  override func tearDown() { try? FileManager.default.removeItem(at: dir) }

  func store() throws -> EspStore {
    let s = EspStore(
      name: "default", directory: dir, keys: MemoryKeyStore(),
      accessibility: .afterFirstUnlockThisDeviceOnly)
    try s.open()
    return s
  }

  var dataURL: URL { dir.appendingPathComponent("default.esp2") }

  func seed() throws -> EspStore {
    let s = try store()
    try s.set(.string("abc"), forKey: "token")
    try s.set(.integer(7), forKey: "n")
    return s
  }

  func testDigestsMatchReferenceVectors() {
    XCTAssertEqual(ValueDigest.of(.string("a/b ü")),
                   "5e37abeb03ab8d9f92d873856a2d6dcfb0f95b56b4ef089990d7cfc2431cf8ec")
    XCTAssertEqual(ValueDigest.of(.stringList(["x", ""])),
                   "01f3e7a7df1ba05a6bde2a169a89819a19df7581176f62b1e87fc87b219f0c15")
    XCTAssertEqual(ValueDigest.of(.legacyString("42")),
                   "d9b285bf92fa8e937726892076767d3f25903eb23f973c8c98d457d2e2fa3f89")
    XCTAssertEqual(ValueDigest.of(.string("")),
                   "28a3d6d537e5d5090d33c042ad97db2081e47f9cc713e983ebb94121172153c8")
  }

  func testRotationReencryptsAndDropsTheOldKey() throws {
    let s = try seed()
    let result = try s.rotateKey(origin: "o")
    XCTAssertEqual(result.keyVersion, 2)
    XCTAssertEqual(try Envelope.readHeader(try Data(contentsOf: dataURL)).keyVersion, 2)
    XCTAssertEqual(try MemoryKeyStore().versions(), [2: .active])
    let r = try store()
    XCTAssertEqual(try r.string(forKey: "token"), "abc")
    XCTAssertEqual(try r.integer(forKey: "n"), 7)
  }

  func testCrashAfterAnyRotationStepIsRepaired() throws {
    for step in 1...4 {
      setUp()
      let s = try seed()
      s.crashAfter = "rotate:\(step)"
      XCTAssertThrowsError(try s.rotateKey(origin: "o"))
      let r = try store()
      XCTAssertEqual(try r.string(forKey: "token"), "abc", "step \(step)")
      let expected: UInt32 = step <= 2 ? 1 : 2
      XCTAssertEqual(try r.currentKeyVersion(), expected, "step \(step)")
      XCTAssertEqual(try MemoryKeyStore().versions(), [expected: .active], "step \(step)")
      XCTAssertFalse(FileManager.default.fileExists(atPath: dataURL.path + ".tmp"))
      XCTAssertEqual(try r.rotateKey(origin: "o").keyVersion, expected + 1)
      XCTAssertEqual(try store().string(forKey: "token"), "abc")
      tearDown()
    }
  }

  let legacy: [(String, StoredValue)] = [
    ("token", .legacyString("abc")), ("count", .legacyString("42")), ("tags", .stringList(["x", ""])),
  ]

  func request(
    _ entries: [(String, StoredValue)], policy: ConflictPolicy = .fail, force: Bool = false,
    digests: [String: String]? = nil
  ) -> MigrationRequest {
    MigrationRequest(
      id: "m-1", source: "legacy:sharedPreferences", entries: entries,
      digests: digests
        ?? Dictionary(uniqueKeysWithValues: entries.map { ($0.0, ValueDigest.of($0.1)) }),
      policy: policy, force: force)
  }

  func testMigrationCommitsVerifiedValuesOnce() throws {
    let outcome = try store().migrate(request(legacy), origin: "o")
    XCTAssertEqual(outcome.migratedKeys, ["token", "count", "tags"])
    XCTAssertEqual(try store().integer(forKey: "count"), 42, "legacy values keep 1.x coercions")
    XCTAssertTrue(try store().migrate(request(legacy), origin: "o").alreadyMigrated)
    try store().rotateKey(origin: "o")
    XCTAssertTrue(try store().migrate(request(legacy), origin: "o").alreadyMigrated)
  }

  func testConflictPolicyAndBadDigests() throws {
    try store().set(.string("native"), forKey: "token")
    XCTAssertThrowsError(try store().migrate(request(legacy), origin: "o")) {
      XCTAssertEqual(($0 as? EspError)?.code, "conflict")
    }
    let before = try Data(contentsOf: dataURL)
    var bad = Dictionary(uniqueKeysWithValues: legacy.map { ($0.0, ValueDigest.of($0.1)) })
    bad["count"] = "00"
    XCTAssertThrowsError(try store().migrate(request(legacy, policy: .overwrite, digests: bad), origin: "o")) {
      XCTAssertEqual(($0 as? EspError)?.code, "verification-failed")
    }
    XCTAssertEqual(try Data(contentsOf: dataURL), before)
    let kept = try store().migrate(request(legacy, policy: .keepTarget), origin: "o")
    XCTAssertEqual(kept.skippedKeys, ["token"])
    XCTAssertEqual(try store().string(forKey: "token"), "native")
  }

  func testCrashDuringMigrationLeavesTargetAndCanBeRetried() throws {
    for step in 1...2 {
      setUp()
      let s = try store()
      s.crashAfter = "migrate:\(step)"
      XCTAssertThrowsError(try s.migrate(request(legacy), origin: "o"))
      let r = try store()
      XCTAssertTrue(try r.allKeys().isEmpty, "step \(step)")
      XCTAssertFalse(try r.migrate(request(legacy), origin: "o").alreadyMigrated)
      XCTAssertEqual(try store().allKeys().count, 3)
      tearDown()
    }
  }
}
