package cn.wfsever.chery.blekey.provisioning

import cn.wfsever.chery.blekey.storage.*
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ProvisioningTests {
    private val config get() = ProvisioningConfiguration.standard("synthetic-app",ByteArray(16) { it.toByte() },"a".repeat(40))
    private val credentials get() = ProvisioningCredentials(SyntheticMaterial.PHONE,"synthetic-dtsp","synthetic-token")
    private val allow = AuthorizationGate { _,_ -> }
    private fun expectFailure(body: () -> Unit) { try { body(); fail("Expected rejection") } catch (_: Exception) {} }
    private class Server(val recipient: TestRecipient) : ProvisioningTransport {
        val calls = mutableListOf<String>(); var failOperation: String? = null
        var keyStatus = 1; var wrongUser = false
        private val cipher = RequestParameterCipher(ByteArray(16) { it.toByte() })
        override fun request(endpoint: String, headers: Map<String,String>, body: ByteArray): ProvisioningResponse {
            val json = JSONObject(String(body)); val operation = json.getString("operation"); calls.add(operation)
            assertEquals("synthetic-dtsp",headers["X-Ingeek-UserId"])
            val parameters = JSONObject(String(cipher.decrypt(json.getString("parameters"))))
            if (operation == "00") { assertEquals(recipient.teeUUID,parameters.getString("teeUUID")); assertFalse(headers.containsKey("Authorization")) }
            else assertEquals("synthetic-authorization",headers["Authorization"])
            if (failOperation == operation) throw java.io.IOException("Synthetic network loss")
            val payload = when (operation) {
                "00" -> JSONObject()
                "35" -> JSONObject().put("vin",SyntheticMaterial.VIN).put("userid","synthetic-dtsp").put("status",keyStatus)
                "37" -> JSONObject().put("vin",SyntheticMaterial.VIN).put("bleMac","00:11:22:33:44:55").put("keyFactor","synthetic-presence-only")
                "31" -> SyntheticMaterial.payload(recipient).apply { if (wrongUser) put("userid","other-user") }
                else -> error("Unexpected operation")
            }
            val result = JSONObject().put("code",0).put("data",JSONObject().put("resData",cipher.encrypt(payload.toString().toByteArray())))
            return ProvisioningResponse(200,mapOf("Authorization" to "synthetic-authorization"),result.toString().toByteArray())
        }
    }
    @Test fun explicitInitializeStatusDownloadAndOfflineMaterialRoundtrip() {
        val identity = TestRecipient(); val backing = MemorySecureStore(); val server = Server(identity)
        val client = ProvisioningClient(config,credentials,identity,server,backing,allow)
        assertTrue(server.calls.isEmpty()); assertEquals("not-initialized",client.status().stage)
        expectFailure { client.queryStatus(SyntheticMaterial.VIN) }; assertTrue(server.calls.isEmpty())
        client.initialize(); assertEquals(listOf("00"),server.calls)
        expectFailure { client.initialize() }; assertEquals(1,server.calls.size)
        val materialStore = AuthorizedMaterialStore(backing,allow)
        expectFailure { client.download(SyntheticMaterial.VIN,materialStore) }
        assertTrue(client.queryStatus(SyntheticMaterial.VIN).allowsDownload)
        assertEquals("saved",client.download(SyntheticMaterial.VIN,materialStore).stage)
        assertArrayEquals(SyntheticMaterial.ROOT,materialStore.loadSessionMaterial(SyntheticMaterial.VIN,SyntheticMaterial.PHONE,identity).rootKey)
        expectFailure { client.download(SyntheticMaterial.VIN,materialStore) }
        assertEquals(listOf("00","35","31"),server.calls)
        val restored = ProvisioningClient(config,credentials,identity,server,backing,allow)
        expectFailure { restored.initialize() }
        expectFailure { ProvisioningClient(config,ProvisioningCredentials("10000000001","synthetic-dtsp","synthetic-token"),identity,server,backing,allow) }
        assertFalse(client.toString().contains("synthetic-token"))
    }
    @Test fun lostInitializationIsNeverAutomaticallyRepeatedAcrossRestart() {
        val identity = TestRecipient(); val backing = MemorySecureStore(); val server = Server(identity).apply { failOperation="00" }
        val client = ProvisioningClient(config,credentials,identity,server,backing,allow)
        expectFailure { client.initialize() }; assertEquals("uncertain",client.status().stage)
        expectFailure { client.initialize() }
        val restarted = ProvisioningClient(config,credentials,identity,server,backing,allow)
        expectFailure { restarted.initialize() }; assertEquals(listOf("00"),server.calls)
    }
    @Test fun journalFailureGateAndStaleStatusStopBeforeDownload() {
        val identity = TestRecipient(); val backing = MemorySecureStore(); val server = Server(identity)
        val denied = ProvisioningClient(config,credentials,identity,server,backing,AuthorizationGate { _,_ -> error("Denied") })
        expectFailure { denied.initialize() }; assertTrue(server.calls.isEmpty())
        backing.failSave = true
        expectFailure { ProvisioningClient(config,credentials,identity,server,backing,allow).initialize() }; assertTrue(server.calls.isEmpty())
        backing.failSave = false
        var time = 1L
        val client = ProvisioningClient(config,credentials,identity,server,backing,allow,monotonicMillis={time})
        client.initialize(); client.queryStatus(SyntheticMaterial.VIN); time = 200_000
        expectFailure { client.download(SyntheticMaterial.VIN,AuthorizedMaterialStore(backing,allow)) }
        assertEquals(listOf("00","35"),server.calls)
    }
    @Test fun failedDownloadAndWrongAccountCannotRetryOrSave() {
        for ((lost,wrong) in listOf(true to false,false to true)) {
            val identity=TestRecipient(); val backing=MemorySecureStore(); val server=Server(identity)
            val client=ProvisioningClient(config,credentials,identity,server,backing,allow)
            client.initialize(); client.queryStatus(SyntheticMaterial.VIN)
            server.failOperation=if(lost) "31" else null; server.wrongUser=wrong
            val material=AuthorizedMaterialStore(backing,allow)
            expectFailure { client.download(SyntheticMaterial.VIN,material) }; assertFalse(material.exists(SyntheticMaterial.VIN))
            expectFailure { client.download(SyntheticMaterial.VIN,material) }
            assertEquals(1,server.calls.count { it == "31" })
        }
    }
    @Test fun separatelyConstructedClientsCannotRepeatInitializationOrEraseAttemptJournal() {
        val identity=TestRecipient(); val backing=MemorySecureStore(); val server=Server(identity)
        val first=ProvisioningClient(config,credentials,identity,server,backing,allow)
        val second=ProvisioningClient(config,credentials,identity,server,backing,allow)
        first.initialize(); expectFailure { second.initialize() }
        first.queryStatus(SyntheticMaterial.VIN)
        server.failOperation="31"
        expectFailure { first.download(SyntheticMaterial.VIN,AuthorizedMaterialStore(backing,allow)) }
        server.failOperation=null
        assertFalse(second.queryStatus(SyntheticMaterial.VIN).allowsDownload)
        expectFailure { second.download(SyntheticMaterial.VIN,AuthorizedMaterialStore(backing,allow)) }
        assertEquals(1,server.calls.count { it == "00" }); assertEquals(1,server.calls.count { it == "31" })
    }
    @Test fun vehicleIdentityQueryAndCredentialRotationDoNotDownloadOrChangeBinding() {
        val identity=TestRecipient(); val backing=MemorySecureStore(); val server=Server(identity)
        val gateCalls=mutableListOf<String>()
        val client=ProvisioningClient(config,credentials,identity,server,backing,AuthorizationGate { op,_ -> gateCalls.add(op) })
        client.initialize()
        val info=client.readVehicleIdentity(SyntheticMaterial.VIN)
        assertEquals("001122334455",info.rawBLEIdentifier); assertTrue(info.hasKeyFactor)
        assertFalse(info.toString().contains("001122334455"))
        client.updateCredentials(ProvisioningCredentials(credentials.phone,credentials.dtspUserId,"synthetic-refreshed-token"))
        client.readVehicleIdentity(SyntheticMaterial.VIN)
        expectFailure { client.updateCredentials(ProvisioningCredentials("10000000001",credentials.dtspUserId,"token")) }
        assertEquals(listOf("00","37","37"),server.calls)
        assertEquals(listOf("00","37","37"),gateCalls)
        assertEquals("ready",client.status().stage)
    }
    @Test fun requestCipherStrictRoundtripAndBounds() {
        val cipher=RequestParameterCipher(ByteArray(16))
        val clear="{\"synthetic\":true}".toByteArray()
        assertArrayEquals(clear,cipher.decrypt(cipher.encrypt(clear)))
        expectFailure { cipher.decrypt("zz") }; expectFailure { cipher.encrypt(ByteArray(16369)) }
        assertFalse(credentials.toString().contains("synthetic-token"))
    }
}
