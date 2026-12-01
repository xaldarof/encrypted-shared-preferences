package io.github.xaldarof.encrypt_shared_preferences.core

import java.io.File
import java.nio.file.Files
import java.util.Collections
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class RotationAndMigrationTest {
    private lateinit var dir: File
    private val alias = "rotation.kek"
    private val events = Collections.synchronizedList(mutableListOf<EspEvent>())
    private val listener: (EspEvent) -> Unit = { events.add(it) }

    private fun store() = EspStore.forTesting("default", dir, SoftwareKeyWrapper(alias)).also { it.open() }

    private fun keyRing() = KeyRing(File(dir, "default.keys"), SoftwareKeyWrapper(alias))

    @BeforeTest
    fun setUp() {
        dir = Files.createTempDirectory("esp-rotation").toFile()
        SoftwareKeyWrapper.keystore.clear()
        EspStore.addListener(listener)
    }

    @AfterTest
    fun tearDown() {
        EspStore.removeListener(listener)
        dir.deleteRecursively()
    }

    // ---- digests -------------------------------------------------------------

    @Test
    fun `digests match the reference vectors shared with Dart and Swift`() {
        assertEquals("5e37abeb03ab8d9f92d873856a2d6dcfb0f95b56b4ef089990d7cfc2431cf8ec",
            ValueDigest.of(StoredValue.string("a/b ü")))
        assertEquals("01f3e7a7df1ba05a6bde2a169a89819a19df7581176f62b1e87fc87b219f0c15",
            ValueDigest.of(StoredValue.stringList(listOf("x", ""))))
        assertEquals("d9b285bf92fa8e937726892076767d3f25903eb23f973c8c98d457d2e2fa3f89",
            ValueDigest.of(StoredValue.legacyString("42")))
        assertEquals("28a3d6d537e5d5090d33c042ad97db2081e47f9cc713e983ebb94121172153c8",
            ValueDigest.of(StoredValue.string("")))
    }

    // ---- rotation ------------------------------------------------------------

    private fun seed(): EspStore = store().apply {
        putString("token", "abc")
        putStringList("tags", listOf("a", "b"))
        remove("tags")
        putLong("n", 7)
    }

    private fun assertIntact(store: EspStore) {
        assertEquals("abc", store.getString("token"))
        assertEquals(7L, store.getLong("n"))
        assertEquals(listOf(Change("tags", EspEvent.Type.REMOVED, 3)), store.changesSince(2).changes.filter { it.key == "tags" })
    }

    @Test
    fun `rotation re-encrypts under a new key and drops the old one`() {
        val store = seed()
        val before = File(dir, "default.esp2").readBytes()
        val result = store.rotateKey("engine:1")
        assertEquals(2, result.keyVersion)
        assertEquals(5, result.revision)
        assertEquals(2, Envelope.readHeader(File(dir, "default.esp2").readBytes()).keyVersion)
        assertFalse(before.contentEquals(File(dir, "default.esp2").readBytes()))
        assertEquals(listOf(2 to KeyRing.State.ACTIVE), keyRing().items().map { it.version to it.state })
        assertEquals(EspEvent(  "default", null, EspEvent.Type.KEY_ROTATED, 5, "engine:1"), events.last())
        assertIntact(store())
        store.putString("after", "x")
        assertEquals("x", store().getString("after"))
    }

    @Test
    fun `a crash after any rotation step leaves the store readable and repaired`() {
        for (step in 1..4) {
            setUp()
            val store = seed()
            store.crashAfter = "rotate:$step"
            assertFailsWith<SimulatedCrash> { store.rotateKey("o") }
            val reopened = store()
            assertIntact(reopened)
            val expectedVersion = if (step <= 2) 1 else 2
            assertEquals(expectedVersion, reopened.keyVersion(), "step $step")
            assertEquals(listOf(expectedVersion to KeyRing.State.ACTIVE),
                keyRing().items().map { it.version to it.state }, "keyring after step $step")
            assertFalse(File(dir, "default.esp2.tmp").exists(), "staged file after step $step")
            // A later rotation still works.
            assertEquals(expectedVersion + 1, reopened.rotateKey("o").keyVersion)
            assertIntact(store())
            tearDown()
        }
    }

    // ---- migration -----------------------------------------------------------

    private fun request(
        entries: Map<String, StoredValue>,
        policy: ConflictPolicy = ConflictPolicy.FAIL,
        force: Boolean = false,
        digests: Map<String, String> = entries.mapValues { ValueDigest.of(it.value) },
    ) = MigrationRequest("m-1", "legacy:sharedPreferences", entries, digests, policy, force)

    private val legacy = mapOf(
        "token" to StoredValue.legacyString("abc"),
        "count" to StoredValue.legacyString("42"),
        "tags" to StoredValue.stringList(listOf("x", "")),
    )

    @Test
    fun `migration commits verified values and records itself`() {
        val store = store()
        val outcome = store.migrate(request(legacy), "engine:1")
        assertEquals(1, outcome.revision)
        assertEquals(listOf("token", "count", "tags"), outcome.migratedKeys)
        assertEquals(42L, store().getLong("count"), "legacy values keep 1.x coercions")
        assertEquals("abc", store().getString("token"))
        assertEquals(EspEvent.Type.MIGRATION_COMPLETED, events.last().type)
        val again = store().migrate(request(legacy), "engine:1")
        assertTrue(again.alreadyMigrated)
        assertEquals(1, store().revision())
        assertFalse(store().migrate(request(legacy, ConflictPolicy.OVERWRITE, force = true), "o").alreadyMigrated)
    }

    @Test
    fun `migration respects the conflict policy`() {
        store().putString("token", "native")
        assertFailsWith<EspException.Conflict> { store().migrate(request(legacy), "o") }
        val kept = store().migrate(request(legacy, ConflictPolicy.KEEP_TARGET), "o")
        assertEquals(listOf("token"), kept.skippedKeys)
        assertEquals("native", store().getString("token"))
        assertEquals("42", store().getString("count"))
    }

    @Test
    fun `a wrong digest aborts and leaves the target untouched`() {
        val store = store()
        store.putString("existing", "1")
        val before = File(dir, "default.esp2").readBytes()
        val bad = legacy.mapValues { ValueDigest.of(it.value) } + ("count" to "00")
        assertFailsWith<EspException.VerificationFailed> {
            store.migrate(request(legacy, ConflictPolicy.OVERWRITE, digests = bad), "o")
        }
        assertTrue(before.contentEquals(File(dir, "default.esp2").readBytes()))
        assertFalse(File(dir, "default.esp2.tmp").exists())
        assertFailsWith<EspException.VerificationFailed> {
            store.migrate(request(legacy, digests = emptyMap()), "o")
        }
    }

    @Test
    fun `a crash during migration leaves the target as it was and can be retried`() {
        for (step in 1..2) {
            setUp()
            val store = store()
            store.crashAfter = "migrate:$step"
            assertFailsWith<SimulatedCrash> { store.migrate(request(legacy), "o") }
            val reopened = store()
            assertTrue(reopened.keys().isEmpty(), "step $step")
            assertFalse(File(dir, "default.esp2.tmp").exists())
            assertFalse(reopened.migrate(request(legacy), "o").alreadyMigrated)
            assertEquals(3, store().keys().size)
            tearDown()
        }
    }

    @Test
    fun `migration records survive rotation`() {
        val store = store()
        store.migrate(request(legacy), "o")
        store.rotateKey("o")
        assertTrue(store().migrate(request(legacy), "o").alreadyMigrated)
    }
}
