package io.github.cherycontrol

import android.content.Context
import java.io.File
import java.security.KeyStore

/** Deletes only this app's BLE namespace; never account login or system bonds. */
internal object LocalBluetoothKeyReset {
    fun clear(context: Context, namespace: String) {
        clearNamespace(context.noBackupFilesDir, namespace) { alias ->
            val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            if (keys.containsAlias(alias)) keys.deleteEntry(alias)
            check(!keys.containsAlias(alias)) { "本机钥匙删除失败，请重试" }
        }
    }

    internal fun clearNamespace(root: File, namespace: String, deleteAlias: (String) -> Unit) {
        require(namespace.matches(Regex("blekey\\.[0-9a-f]{64}")))
        val directory = File(root, "chery-ble-$namespace")
        // Reject unexpected links before touching any files outside our namespace.
        check(directory.canonicalFile == File(root.canonicalFile, directory.name))
        if (directory.exists()) {
            val records = checkNotNull(directory.listFiles()) { "无法读取本机钥匙目录" }
            check(records.all { it.isFile && it.canonicalFile == File(directory.canonicalFile, it.name) }) {
                "本机钥匙目录包含异常文件，请先检查"
            }
            records.forEach { check(it.delete()) { "本机钥匙文件删除失败，请重试" } }
            check(directory.delete() && !directory.exists()) { "本机钥匙目录删除失败，请重试" }
        }
        deleteAlias("cn.wfsever.chery.blekey.rsa.$namespace")
        deleteAlias("cn.wfsever.chery.blekey.store.$namespace")
    }
}
