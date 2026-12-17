package cn.wfsever.chery.blekey.storage

import cn.wfsever.chery.blekey.provisioning.AuthorizationGate
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.security.KeyPairGenerator
import java.security.spec.MGF1ParameterSpec
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec

class MemorySecureStore : SecureBlobStore {
    private val values = mutableMapOf<String,ByteArray>()
    var failSave = false
    override fun load(name: String) = values[name]?.clone()
    override fun save(name: String, value: ByteArray) { check(!failSave) { "Synthetic storage failure" }; values[name]=value.clone() }
    override fun delete(name: String) { values.remove(name) }
}
class TestRecipient : TargetIdentity {
    private val pair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
    override val deviceId = "00000000-0000-4000-8000-000000000001"
    override val publicKeySPKI: ByteArray get() = pair.public.encoded.clone()
    override fun unwrapTransportKey(ciphertext: ByteArray): ByteArray = Cipher.getInstance("RSA/ECB/OAEPPadding").run {
        init(Cipher.DECRYPT_MODE,pair.private,OAEPParameterSpec("SHA-1","MGF1",MGF1ParameterSpec.SHA1,PSource.PSpecified.DEFAULT)); doFinal(ciphertext)
    }
    fun wrap(bytes: ByteArray): ByteArray = Cipher.getInstance("RSA/ECB/OAEPPadding").run {
        init(Cipher.ENCRYPT_MODE,pair.public,OAEPParameterSpec("SHA-1","MGF1",MGF1ParameterSpec.SHA1,PSource.PSpecified.DEFAULT)); doFinal(bytes)
    }
}
object SyntheticMaterial {
    const val VIN = "LVVTEST0000000001"
    const val PHONE = "10000000000"
    val ROOT = ByteArray(16) { (it+1).toByte() }
    fun der(tag: Int, data: ByteArray): ByteArray {
        val length = when { data.size < 128 -> byteArrayOf(data.size.toByte()); data.size < 256 -> byteArrayOf(0x81.toByte(),data.size.toByte()); else -> byteArrayOf(0x82.toByte(),(data.size shr 8).toByte(),data.size.toByte()) }
        return byteArrayOf(tag.toByte()) + length + data
    }
    fun bytesHex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it.toInt() and 255) }
    fun payload(identity: TestRecipient): JSONObject {
        val transport = ByteArray(32) { (it+2).toByte() }; val nonce = ByteArray(12) { it.toByte() }
        val description = der(0x30,der(2,byteArrayOf(3))+der(0x30,ByteArray(0)))
        val encrypted = Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.ENCRYPT_MODE,SecretKeySpec(transport,"AES"),GCMParameterSpec(128,nonce)); updateAAD(description); doFinal(ROOT)
        }
        val envelope = der(0x30,der(2,byteArrayOf(0))+der(4,identity.wrap(transport))+der(4,nonce)+description+
            der(4,encrypted.copyOfRange(0,16))+der(4,encrypted.copyOfRange(16,32)))
        val header = ByteArray(15); "INGEEK".toByteArray().copyInto(header); header[11]=128.toByte(); header[12]=1
        header[13]=(envelope.size shr 8).toByte(); header[14]=envelope.size.toByte()
        val info = ByteArray(147); PHONE.toByteArray().copyInto(info,119)
        return JSONObject().put("vin",VIN).put("userid","synthetic-dtsp").put("deviceId",identity.deviceId)
            .put("vckInfo",bytesHex(info)).put("df","010203").put("encKey",bytesHex(header+envelope))
    }
    fun record(identity: TestRecipient): AuthorizedMaterial = AuthorizedMaterial.fromDownload(payload(identity),VIN,PHONE,identity,"2026-01-01T00:00:00Z")
}
class MaterialTests {
    private fun expectFailure(body: () -> Unit) { try { body(); fail("Expected rejection") } catch (_: Exception) {} }
    @Test fun recipientAndGCMIntegrityAndAccountAreEnforced() {
        val identity = TestRecipient(); val material = SyntheticMaterial.record(identity)
        val session = material.verifyAndUnwrap(identity,SyntheticMaterial.VIN,SyntheticMaterial.PHONE)
        assertArrayEquals(SyntheticMaterial.ROOT,session.rootKey)
        assertEquals(150,session.authorizationPayload.size)
        val copy = session.rootKey; copy.fill(0); assertArrayEquals(SyntheticMaterial.ROOT,session.rootKey)
        expectFailure { material.verifyAndUnwrap(TestRecipient(),SyntheticMaterial.VIN,SyntheticMaterial.PHONE) }
        expectFailure { material.verifyAndUnwrap(identity,SyntheticMaterial.VIN,"10000000001") }
        expectFailure { material.verifyAndUnwrap(identity,"LVVTEST0000000002",SyntheticMaterial.PHONE) }
        val mutated = SyntheticMaterial.payload(identity)
        val packet = hex(mutated.getString("encKey"),4111); packet[packet.lastIndex]=(packet.last().toInt() xor 1).toByte()
        mutated.put("encKey",SyntheticMaterial.bytesHex(packet))
        expectFailure { AuthorizedMaterial.fromDownload(mutated,SyntheticMaterial.VIN,SyntheticMaterial.PHONE,identity,"")
            .verifyAndUnwrap(identity,SyntheticMaterial.VIN,SyntheticMaterial.PHONE) }
        assertFalse(material.toString().contains(SyntheticMaterial.PHONE)); session.destroy()
    }
    @Test fun materialStoreDoesNotOverwriteAndRequiresGate() {
        val identity = TestRecipient(); val backing = MemorySecureStore(); val operations = mutableListOf<String>()
        val store = AuthorizedMaterialStore(backing, AuthorizationGate { op,_ -> operations.add(op) })
        store.saveNew(SyntheticMaterial.record(identity),identity,SyntheticMaterial.VIN,SyntheticMaterial.PHONE)
        expectFailure { store.saveNew(SyntheticMaterial.record(identity),identity,SyntheticMaterial.VIN,SyntheticMaterial.PHONE) }
        assertArrayEquals(SyntheticMaterial.ROOT,store.loadSessionMaterial(SyntheticMaterial.VIN,SyntheticMaterial.PHONE,identity).rootKey)
        assertTrue(operations.contains("load-material"))
        val blocked = AuthorizedMaterialStore(backing,AuthorizationGate { _,_ -> throw IllegalStateException("Denied") })
        expectFailure { blocked.loadSessionMaterial(SyntheticMaterial.VIN,SyntheticMaterial.PHONE,identity) }
    }
    @Test fun malformedDERAndHeaderAreRejected() {
        expectFailure { WrappedKeyEnvelope.parse(byteArrayOf(0x30,0x80.toByte())) }
        val identity = TestRecipient(); val payload = SyntheticMaterial.payload(identity)
        val info = hex(payload.getString("vckInfo"),508); info[119]=('9'.code).toByte(); payload.put("vckInfo",SyntheticMaterial.bytesHex(info))
        expectFailure { AuthorizedMaterial.fromDownload(payload,SyntheticMaterial.VIN,SyntheticMaterial.PHONE,identity,"") }
    }
}
