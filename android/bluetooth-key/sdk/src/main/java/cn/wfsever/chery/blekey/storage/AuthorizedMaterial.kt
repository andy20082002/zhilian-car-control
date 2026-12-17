package cn.wfsever.chery.blekey.storage

import cn.wfsever.chery.blekey.provisioning.AuthorizationGate
import org.json.JSONObject
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Fresh session data only. Bytes are defensive copies; callers must clear temporary root bytes. */
class VerifiedSessionMaterial internal constructor(
    val vin: String, val accountPhone: String, val targetFingerprint: String, val targetDeviceId: String,
    rootKey: ByteArray, authorizationPayload: ByteArray
) {
    private val root = rootKey.clone()
    private val authorization = authorizationPayload.clone()
    @Volatile private var destroyed = false
    val rootKey: ByteArray get() { check(!destroyed) { "Session material destroyed" }; return root.clone() }
    val authorizationPayload: ByteArray get() { check(!destroyed) { "Session material destroyed" }; return authorization.clone() }
    fun destroy() { destroyed = true; root.fill(0); authorization.fill(0) }
    override fun toString() = "VerifiedSessionMaterial([redacted])"
}

/** Strict DER wrapper recovered from the software-classic counterpart. AuthorizationList stays
 * authenticated opaque DER; this parser does not interpret or waive its key-use policy.
 */
class WrappedKeyEnvelope private constructor(
    private val wrapped: ByteArray, private val nonce: ByteArray, private val aad: ByteArray,
    private val ciphertext: ByteArray, private val tag: ByteArray
) {
    fun unwrap(identity: TargetIdentity): ByteArray {
        val transport = identity.unwrapTransportKey(wrapped.clone())
        try {
            require(transport.size == 32) { "Unsupported transport key width" }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE,SecretKeySpec(transport,"AES"),GCMParameterSpec(128,nonce))
            cipher.updateAAD(aad)
            return cipher.doFinal(ciphertext + tag)
        } finally { transport.fill(0) }
    }
    override fun toString() = "WrappedKeyEnvelope([redacted])"
    private class Reader(val bytes: ByteArray) {
        var offset = 0
        data class Element(val value: ByteArray, val encoded: ByteArray)
        fun element(tag: Int): Element {
            val start = offset
            require(offset < bytes.size && bytes[offset++].toInt() and 255 == tag) { "Invalid DER tag" }
            require(offset < bytes.size)
            val first = bytes[offset++].toInt() and 255
            var count = first
            if (first and 128 != 0) {
                val width = first and 127
                require(width in 1..2 && width <= bytes.size-offset && bytes[offset] != 0.toByte())
                count = 0
                repeat(width) { count = (count shl 8) or (bytes[offset++].toInt() and 255) }
                require(count >= 128 && (width == 1 || count >= 256))
            }
            require(count <= bytes.size-offset)
            val value = bytes.copyOfRange(offset,offset+count); offset += count
            return Element(value,bytes.copyOfRange(start,offset))
        }
        fun end() { require(offset == bytes.size) { "Trailing DER" } }
    }
    companion object {
        fun parse(der: ByteArray): WrappedKeyEnvelope {
            require(der.size <= 4096)
            val outer = Reader(der); val sequence = outer.element(0x30); outer.end()
            val reader = Reader(sequence.value)
            require(reader.element(2).value.contentEquals(byteArrayOf(0)))
            val transport = reader.element(4).value
            val iv = reader.element(4).value
            val description = reader.element(0x30)
            val encrypted = reader.element(4).value
            val tag = reader.element(4).value; reader.end()
            val info = Reader(description.value)
            require(info.element(2).value.contentEquals(byteArrayOf(3)))
            info.element(0x30); info.end()
            require(transport.size in 1..1024 && iv.size == 12 && encrypted.size in listOf(16,24,32) && tag.size == 16)
            return WrappedKeyEnvelope(transport,iv,description.encoded,encrypted,tag)
        }
    }
}

class AuthorizedMaterial private constructor(
    private val encoded: ByteArray, val vin: String, private val phone: String,
    val targetDeviceId: String, val targetFingerprint: String,
    private val info: ByteArray, private val df: ByteArray, private val keyBytes: Int,
    private val envelope: WrappedKeyEnvelope
) {
    fun verifyAndUnwrap(identity: TargetIdentity, expectedVIN: String, expectedPhone: String): VerifiedSessionMaterial {
        require(vin == expectedVIN && phone == expectedPhone) { "Vehicle/account binding mismatch" }
        require(identity.deviceId == targetDeviceId && identity.fingerprint == targetFingerprint) { "Recipient binding mismatch" }
        val root = envelope.unwrap(identity)
        try { require(root.size == keyBytes); return VerifiedSessionMaterial(vin,phone,targetFingerprint,targetDeviceId,root,df+info) }
        finally { root.fill(0) }
    }
    internal fun encodedCopy() = encoded.clone()
    override fun toString() = "AuthorizedMaterial([redacted])"
    companion object {
        fun parse(record: ByteArray): AuthorizedMaterial {
            require(record.size <= 16384)
            val json = JSONObject(strictUTF8(record))
            require(json.getInt("version") == 1)
            val vin = json.getString("vin"); require(validVIN(vin))
            val phone = json.getString("accountPhone"); require(phone.matches(Regex("[0-9]{11}")))
            val device = json.getString("targetDeviceID"); java.util.UUID.fromString(device)
            val fingerprint = json.getString("targetFingerprint"); require(fingerprint.matches(Regex("[0-9a-f]{64}")))
            val payload = json.getJSONObject("payload")
            val info = hex(payload.getString("vckInfo"),508)
            val df = hex(payload.getString("df"),508)
            require(info.size == 147 && df.size+info.size <= 508)
            require(String(info.copyOfRange(119,130),Charsets.UTF_8) == phone) { "Material account mismatch" }
            val packet = hex(payload.getString("encKey"),4111)
            require(packet.size >= 15 && packet.copyOfRange(0,6).contentEquals("INGEEK".toByteArray(Charsets.US_ASCII)) && packet[12] == 1.toByte())
            // Bytes 6..9 remain uninterpreted identity/version metadata, not guessed enums.
            val length = ((packet[13].toInt() and 255) shl 8) or (packet[14].toInt() and 255)
            val bits = ((packet[10].toInt() and 255) shl 8) or (packet[11].toInt() and 255)
            require(length == packet.size-15 && bits in listOf(128,256))
            val envelope = WrappedKeyEnvelope.parse(packet.copyOfRange(15,packet.size))
            return AuthorizedMaterial(record.clone(),vin,phone,device,fingerprint,info,df,bits/8,envelope)
        }
        fun fromDownload(payload: JSONObject, vin: String, phone: String, identity: TargetIdentity, downloadedAt: String): AuthorizedMaterial {
            val material = JSONObject()
            listOf("vckInfo","df","encKey").forEach { key -> material.put(key,payload.getString(key)) }
            val record = JSONObject().put("version",1).put("vin",vin).put("accountPhone",phone)
                .put("targetDeviceID",identity.deviceId).put("targetFingerprint",identity.fingerprint)
                .put("downloadedAt",downloadedAt).put("payload",material)
            return parse(record.toString().toByteArray(Charsets.UTF_8))
        }
    }
}

class AuthorizedMaterialStore(private val storage: SecureBlobStore, private val gate: AuthorizationGate) {
    private fun name(vin: String): String { require(validVIN(vin)); return "material-" + sha256(vin.toByteArray()).take(32) }
    fun exists(vin: String): Boolean = storage.load(name(vin)) != null
    fun saveNew(material: AuthorizedMaterial, identity: TargetIdentity, expectedVIN: String, expectedPhone: String) = synchronized(writeLock) {
        gate.requireAccess("save-material",expectedVIN)
        check(!exists(expectedVIN)) { "Existing material is never overwritten" }
        material.verifyAndUnwrap(identity,expectedVIN,expectedPhone).destroy()
        storage.save(name(expectedVIN),material.encodedCopy())
    }
    companion object { private val writeLock = Any() }
    fun loadSessionMaterial(vin: String, phone: String, identity: TargetIdentity): VerifiedSessionMaterial {
        gate.requireAccess("load-material",vin)
        val bytes = storage.load(name(vin)) ?: error("No local material")
        return try { AuthorizedMaterial.parse(bytes).verifyAndUnwrap(identity,vin,phone) } finally { bytes.fill(0) }
    }
}
internal fun validVIN(vin: String) = vin.matches(Regex("[A-HJ-NPR-Z0-9]{17}"))
internal fun strictUTF8(bytes: ByteArray): String = Charsets.UTF_8.newDecoder()
    .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT).onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
    .decode(java.nio.ByteBuffer.wrap(bytes)).toString()
internal fun hex(value: String, maxBytes: Int): ByteArray {
    require(value.length % 2 == 0 && value.length <= maxBytes*2 && value.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' })
    return ByteArray(value.length/2) { index -> value.substring(index*2,index*2+2).toInt(16).toByte() }
}
