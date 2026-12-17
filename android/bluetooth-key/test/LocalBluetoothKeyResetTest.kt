package io.github.cherycontrol

import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.io.File

class LocalBluetoothKeyResetTest {
    @Test fun resetIsScopedAndRepeatable() {
        val root = Files.createTempDirectory("ble-reset").toFile()
        try {
            val namespace = "blekey." + "a".repeat(64)
            val records = File(root, "chery-ble-$namespace").apply { mkdirs() }
            File(records, "target-identity.enc.bak").writeText("test")
            File(records, "session.enc").writeText("test")
            val login = File(root, "login").apply { writeText("preserve") }
            val other = File(root, "chery-ble-blekey." + "b".repeat(64)).apply { mkdirs() }
            val aliases = mutableListOf<String>()
            repeat(2) { LocalBluetoothKeyReset.clearNamespace(root, namespace, aliases::add) }
            assertFalse(records.exists())
            assertEquals("preserve", login.readText())
            assertTrue(other.exists())
            assertEquals(listOf("cn.wfsever.chery.blekey.rsa.$namespace", "cn.wfsever.chery.blekey.store.$namespace"), aliases.take(2))
        } finally { root.deleteRecursively() }
    }
    @Test fun invalidNamespaceDoesNotDeleteAnything() {
        val root = Files.createTempDirectory("ble-reset").toFile()
        try {
            val preserved = File(root, "login").apply { writeText("preserve") }
            assertThrows(IllegalArgumentException::class.java) {
                LocalBluetoothKeyReset.clearNamespace(root, "../login") { fail("Unexpected keystore deletion") }
            }
            assertTrue(preserved.exists())
        } finally { root.deleteRecursively() }
    }
    @Test fun unexpectedSubdirectoryIsNotTraversed() {
        val root = Files.createTempDirectory("ble-reset").toFile()
        try {
            val namespace = "blekey." + "a".repeat(64)
            val nested = File(root, "chery-ble-$namespace/unexpected").apply { mkdirs() }
            val preserved = File(nested, "data").apply { writeText("preserve") }
            assertThrows(IllegalStateException::class.java) {
                LocalBluetoothKeyReset.clearNamespace(root, namespace) { fail("Unexpected keystore deletion") }
            }
            assertTrue(preserved.exists())
        } finally { root.deleteRecursively() }
    }

    @Test fun keystoreFailureIsReported() {
        val root = Files.createTempDirectory("ble-reset").toFile()
        try {
            assertThrows(IllegalStateException::class.java) {
                LocalBluetoothKeyReset.clearNamespace(root, "blekey." + "a".repeat(64)) { error("Keystore unavailable") }
            }
        } finally { root.deleteRecursively() }
    }
}
