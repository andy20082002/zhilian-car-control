package cn.wfsever.chery.blekey.storage

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONObject
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.spec.MGF1ParameterSpec
import java.util.Base64
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

/** RSA recipient interface also allows JVM test identities; never imports another app's private key. */
interface TargetIdentity {
    val deviceId: String
    val publicKeySPKI: ByteArray
    val fingerprint: String get() = sha256(publicKeySPKI)
    val taUUID: String get() = "AABBCCDDAABBCCDDEEFF200000000020"
    val teeUUID: String get() = Base64.getEncoder().encodeToString(publicKeySPKI)
    fun unwrapTransportKey(ciphertext: ByteArray): ByteArray
}
internal fun sha256(data: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it.toInt() and 255) }

/** Explicit creation only. AndroidKeyStore keeps the RSA private key non-exportable.
 * TA marker and SPKI encoding mirror the recovered software-classic counterpart;
 * they do not assert server acceptance or hardware attestation.
 */
class AndroidTargetIdentity private constructor(override val deviceId: String, private val alias: String) : TargetIdentity {
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    override val publicKeySPKI: ByteArray get() = checkNotNull(store().getCertificate(alias)).publicKey.encoded.clone()
    override fun unwrapTransportKey(ciphertext: ByteArray): ByteArray {
        require(ciphertext.size == 256) { "Recipient RSA width mismatch" }
        val key = store().getKey(alias,null) as? PrivateKey ?: error("Local identity unavailable")
        val cipher = Cipher.getInstance("RSA/ECB/OAEPPadding")
        cipher.init(Cipher.DECRYPT_MODE,key,OAEPParameterSpec("SHA-1","MGF1",MGF1ParameterSpec.SHA1,PSource.PSpecified.DEFAULT))
        return cipher.doFinal(ciphertext)
    }
    override fun toString() = "AndroidTargetIdentity([redacted])"
    companion object {
        private fun alias(namespace: String): String {
            require(namespace.matches(Regex("[A-Za-z0-9_.-]{1,80}")))
            return "cn.wfsever.chery.blekey.rsa.$namespace"
        }
        fun load(namespace: String, storage: SecureBlobStore): AndroidTargetIdentity? {
            val alias = alias(namespace)
            val data = storage.load("target-identity")
            val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val present = keys.containsAlias(alias)
            if (data == null && !present) return null
            check(data != null && present) { "Identity storage inconsistent; explicit recovery required" }
            val json = JSONObject(String(data,Charsets.UTF_8))
            check(json.getInt("version") == 1)
            val id = json.getString("deviceId"); UUID.fromString(id)
            val identity = AndroidTargetIdentity(id, alias)
            check(identity.fingerprint == json.getString("fingerprint")) { "Identity fingerprint mismatch" }
            return identity
        }
        @Synchronized fun createExplicitly(namespace: String, storage: SecureBlobStore): AndroidTargetIdentity {
            check(load(namespace,storage) == null) { "Identity already exists; no replacement performed" }
            val alias = alias(namespace)
            val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA,"AndroidKeyStore")
            generator.initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(2048).setDigests(KeyProperties.DIGEST_SHA1)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP).build())
            generator.generateKeyPair()
            val identity = AndroidTargetIdentity(UUID.randomUUID().toString(),alias)
            storage.save("target-identity",JSONObject().put("version",1).put("deviceId",identity.deviceId)
                .put("fingerprint",identity.fingerprint).toString().toByteArray(Charsets.UTF_8))
            return identity
        }
    }
}
