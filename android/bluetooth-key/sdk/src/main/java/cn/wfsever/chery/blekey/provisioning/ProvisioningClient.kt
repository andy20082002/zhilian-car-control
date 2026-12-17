package cn.wfsever.chery.blekey.provisioning

import cn.wfsever.chery.blekey.storage.*
import org.json.JSONObject
import java.net.URL
import java.net.HttpURLConnection
import javax.net.ssl.HttpsURLConnection
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import java.util.UUID

/** Caller-enforced entitlement. No allow-all default. May call the integrator's authorization service.
 * Neither the old app's removed activation-code flow nor manufacturer authorization is fabricated here.
 */
fun interface AuthorizationGate { fun requireAccess(operation: String, vin: String?) }
class ProvisioningFailure(val kind: String) : Exception("Provisioning stopped: $kind")

class ProvisioningCredentials(val phone: String, val dtspUserId: String, internal val sdkToken: String) {
    init {
        require(phone.matches(Regex("[0-9]{11}")))
        require(dtspUserId.matches(Regex("[A-Za-z0-9_.-]{1,120}")))
        require(sdkToken.isNotEmpty() && sdkToken.length <= 8192 && sdkToken.all { it.code in 33..126 && it != ';' })
    }
    override fun toString() = "ProvisioningCredentials([redacted])"
}
class ProvisioningConfiguration(
    val endpoint: String, internal val appId: String, transportKey: ByteArray,
    internal val applicationFingerprint: String,
    internal val system: String = "13", internal val model: String = "AndroidCompatPhone", internal val brand: String = "Custom",
    internal val statusFreshnessMillis: Long = 120_000
) {
    internal val transportKey = transportKey.clone()
    init {
        val url = URL(endpoint)
        require(url.protocol == "https" && !url.host.isNullOrEmpty() && url.userInfo == null && url.query == null && url.ref == null)
        require(transportKey.size == 16 && applicationFingerprint.matches(Regex("[A-Fa-f0-9]{40}")))
        require(statusFreshnessMillis in 1..600_000)
        listOf(appId,system,model,brand).forEach { require(it.isNotEmpty() && it.length <= 256 && it.none { ch -> ch.code < 32 || ch.code > 126 }) }
    }
    override fun toString() = "ProvisioningConfiguration([redacted])"
    companion object {
        /** Endpoint and wire constants recovered from Chery's original wrapper. App-scoped
         * interoperability credentials must be supplied by the authorized integrator. */
        fun standard(appId: String, transportKey: ByteArray, applicationFingerprint: String) = ProvisioningConfiguration(
            "https://cloudrivechery.mychery.com/cheryAppData/DKtrans/business",appId,transportKey,applicationFingerprint)
    }
}
class ProvisioningResponse(val status: Int, val headers: Map<String,String>, val body: ByteArray) {
    override fun toString() = "ProvisioningResponse([redacted])"
}
fun interface ProvisioningTransport {
    /** Exactly one HTTP attempt; implementations must not retry mutation requests. */
    fun request(endpoint: String, headers: Map<String,String>, body: ByteArray): ProvisioningResponse
}
/** Blocking transport: call provisioning on a worker thread. Redirects and blind retries disabled. */
class HttpsProvisioningTransport : ProvisioningTransport {
    override fun request(endpoint: String, headers: Map<String,String>, body: ByteArray): ProvisioningResponse {
        val connection = URL(endpoint).openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.requestMethod = "POST"; connection.connectTimeout = 20_000; connection.readTimeout = 20_000
            connection.doOutput = true; connection.setFixedLengthStreamingMode(body.size)
            headers.forEach { (k,v) -> require(!k.contains('\r') && !k.contains('\n') && !v.contains('\r') && !v.contains('\n')); connection.setRequestProperty(k,v) }
            connection.outputStream.use { it.write(body) }
            val status = connection.responseCode
            val responseHeaders = connection.headerFields.filterKeys { it != null }.mapValues { it.value.firstOrNull().orEmpty() }
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val response = stream?.use { it.readNBytesCompat(131_073) } ?: ByteArray(0)
            if (response.size > 131_072) throw ProvisioningFailure("response-too-large")
            return ProvisioningResponse(status,responseHeaders,response)
        } finally { connection.disconnect() }
    }
}

/** Request wrapper only: AES128 CBC, zero IV, PKCS#7, lowercase hex. Not BLE encryption. */
class RequestParameterCipher(key: ByteArray) {
    private val key = key.clone()
    init { require(key.size == 16) }
    fun encrypt(clear: ByteArray): String {
        require(clear.size <= 16368); strictUTF8(clear)
        val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        cipher.init(Cipher.ENCRYPT_MODE,SecretKeySpec(key,"AES"),IvParameterSpec(ByteArray(16)))
        return cipher.doFinal(clear).joinToString("") { "%02x".format(it.toInt() and 255) }
    }
    fun decrypt(carrier: String): ByteArray {
        require(carrier.isNotEmpty() && carrier.length <= 32768 && carrier.length % 32 == 0)
        val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        cipher.init(Cipher.DECRYPT_MODE,SecretKeySpec(key,"AES"),IvParameterSpec(ByteArray(16)))
        val clear = cipher.doFinal(hex(carrier,16384)); strictUTF8(clear); return clear
    }
    override fun toString() = "RequestParameterCipher([redacted])"
}

/** Explicit 00 -> fresh 35 -> optionally 31; separate read-only 37. There is no register32 or command implementation.
 * Constructors/load/status do not enroll or download. Attempt journals are persisted BEFORE HTTP.
 * One instance owns its namespace. Integrators must not race instances sharing the same store.
 */
class ProvisioningClient(
    private val configuration: ProvisioningConfiguration,
    private var credentials: ProvisioningCredentials,
    private val identity: TargetIdentity,
    private val transport: ProvisioningTransport,
    private val storage: SecureBlobStore,
    private val gate: AuthorizationGate,
    private val nowMillis: () -> Long = { System.currentTimeMillis() },
    private val monotonicMillis: () -> Long = { System.nanoTime()/1_000_000 }
) {
    data class Status(val stage: String, val keyStatus: Int? = null, val allowsDownload: Boolean = false, val keyType: Int? = null)
    private val cipher = RequestParameterCipher(configuration.transportKey)
    private val binding: String
    private var session: JSONObject? = null
    private var freshVIN: String? = null
    private var freshStatus: Int? = null
    private var freshTime = 0L
    private var active = false
    init {
        UUID.fromString(identity.deviceId)
        require(identity.publicKeySPKI.size in 128..1024)
        val parts = listOf(configuration.endpoint,configuration.appId,configuration.applicationFingerprint,
            sha256(configuration.transportKey),configuration.system,configuration.model,configuration.brand,
            credentials.phone,credentials.dtspUserId,identity.deviceId,identity.fingerprint)
        binding = sha256(parts.joinToString("\u0000").toByteArray(Charsets.UTF_8))
        storage.load("provisioning-session")?.let { bytes ->
            val saved = JSONObject(strictUTF8(bytes))
            check(saved.getInt("version") == 1 && saved.getString("binding") == binding) { "Provisioning binding mismatch" }
            check(saved.getString("deviceId") == identity.deviceId && saved.getString("fingerprint") == identity.fingerprint)
            check(saved.getBoolean("initializationAttempted"))
            check(!saved.getBoolean("initialized") || saved.getString("authorization").isNotEmpty())
            val attempts = saved.getJSONObject("attempts"); check(attempts.length() <= 50)
            attempts.keys().forEach { vin ->
                check(validVIN(vin) && attempts.getString(vin) in listOf("attempting","uncertain","rejected","saved"))
                if (attempts.getString(vin) == "attempting") attempts.put(vin,"uncertain")
            }
            check(saved.getString("stage") in listOf("initializing","ready","statusRead","downloading","saved","uncertain","rejected"))
            if (saved.getString("stage") in listOf("initializing","downloading")) saved.put("stage","uncertain")
            session = saved
            bytes.fill(0)
        }
    }
    override fun toString() = "ProvisioningClient([redacted])"
    @Synchronized fun status(): Status {
        val stage = session?.getString("stage") ?: "not-initialized"
        val vin = freshVIN
        val age = monotonicMillis()-freshTime
        val allowed = stage == "statusRead" && vin != null && freshStatus in listOf(1,2) && age >= 0 &&
            age <= configuration.statusFreshnessMillis && session?.getJSONObject("attempts")?.has(vin) == false
        return Status(stage,if (stage == "statusRead") freshStatus else null,allowed)
    }
    private inline fun <T> operation(work: () -> T): T = synchronized(operationLock) {
        if (active) throw ProvisioningFailure("busy")
        active = true
        try { work() } finally { active = false }
    }
    companion object {
        // Serialize this process's explicit provisioning mutations, including separate clients.
        // Multi-process applications must additionally supply a process-safe store/owner service.
        private val operationLock = Any()
    }
    @Synchronized fun initialize(): Status = operation {
        gate.requireAccess("00",null)
        if (session != null || storage.load("provisioning-session") != null) throw ProvisioningFailure("initialization-already-attempted")
        session = JSONObject().put("version",1).put("binding",binding).put("deviceId",identity.deviceId)
            .put("fingerprint",identity.fingerprint).put("initializationAttempted",true).put("initialized",false)
            .put("authorization","").put("stage","initializing").put("attempts",JSONObject())
        try {
            persist()
            val parameters = targetParameters().put("userid",credentials.dtspUserId).put("mobileNo",credentials.phone).put("sign",configuration.applicationFingerprint)
            request("00",parameters,JSONObject().put("userid",credentials.dtspUserId).put("mobileNo",credentials.phone))
            if (session!!.getString("authorization").isEmpty()) throw ProvisioningFailure("missing-authorization")
            session!!.put("initialized",true).put("stage","ready"); persist(); Status("ready")
        } catch (error: Exception) { failure(null,error); throw safe(error) }
    }
    /** Token rotation only; account identity, configuration and enrolled target cannot change. */
    @Synchronized fun updateCredentials(value: ProvisioningCredentials) = operation {
        if (session == null) throw ProvisioningFailure("not-initialized")
        if (value.phone != credentials.phone || value.dtspUserId != credentials.dtspUserId) throw ProvisioningFailure("binding-mismatch")
        credentials = value
    }
    class VehicleIdentity internal constructor(
        val vin: String, val bleIdentifier: String?, val bleMAC: String?,
        val serial: String?, val factoryNumber: String?, val hasKeyFactor: Boolean
    ) {
        /** Prefer explicit bleMac. Never infer it from a hashed advertisement name. */
        val rawBLEIdentifier: String? get() = bleMAC ?: bleIdentifier
        override fun toString() = "VehicleIdentity([redacted])"
    }
    /** Read-only operation37; no material download, key registration, or BLE connection. */
    @Synchronized fun readVehicleIdentity(vin: String): VehicleIdentity = operation {
        gate.requireAccess("37",vin); ready(vin)
        val payload = clearPayload(request("37",JSONObject().put("vin",vin)))
        if (payload.has("vin") && payload.getString("vin").uppercase(java.util.Locale.ROOT) != vin) throw ProvisioningFailure("vehicle-mismatch")
        if (payload.has("userid") && userString(payload.get("userid")) != credentials.dtspUserId) throw ProvisioningFailure("account-mismatch")
        fun text(key: String): String? = (payload.opt(key) as? String)?.trim()?.takeIf { it.isNotEmpty() }
        fun identifier(key: String): String? {
            val value = text(key)?.replace(":", "")?.replace("-", "")?.uppercase(java.util.Locale.ROOT) ?: return null
            return value.takeIf { it.matches(Regex("[A-F0-9]{12}")) }
        }
        val bleId = identifier("bleId"); val mac = identifier("bleMac")
        if (bleId != null && mac != null && bleId != mac) throw ProvisioningFailure("conflicting-identifiers")
        VehicleIdentity(vin,bleId,mac,text("bleSn"),text("factoryNo"),text("keyFactor") != null)
    }
    @Synchronized fun queryStatus(vin: String): Status = operation {
        gate.requireAccess("35",vin); ready(vin)
        freshVIN = null; freshStatus = null
        val payload = clearPayload(request("35",JSONObject().put("vin",vin)))
        if (payload.has("vin") && payload.getString("vin") != vin) throw ProvisioningFailure("vehicle-mismatch")
        if (payload.has("userid") && userString(payload.get("userid")) != credentials.dtspUserId) throw ProvisioningFailure("account-mismatch")
        val state = integer(payload.get("status"))
        val keyType = payload.opt("type")?.let { runCatching { integer(it) }.getOrNull() }
        freshVIN = vin; freshStatus = state; freshTime = monotonicMillis()
        session!!.put("stage","statusRead"); persist()
        Status("statusRead",state,state in listOf(1,2) && !session!!.getJSONObject("attempts").has(vin),keyType)
    }
    @Synchronized fun download(vin: String, materialStore: AuthorizedMaterialStore): Status = operation {
        gate.requireAccess("31",vin); ready(vin)
        if (materialStore.exists(vin)) throw ProvisioningFailure("existing-material")
        val persisted = storage.load("provisioning-session") ?: throw ProvisioningFailure("missing-journal")
        val persistedSession = try { JSONObject(strictUTF8(persisted)) } finally { persisted.fill(0) }
        if (persistedSession.getString("binding") != binding) throw ProvisioningFailure("binding-mismatch")
        if (persistedSession.getJSONObject("attempts").has(vin)) throw ProvisioningFailure("download-already-attempted")
        val attempts = session!!.getJSONObject("attempts")
        if (attempts.has(vin)) throw ProvisioningFailure("download-already-attempted")
        val age = monotonicMillis()-freshTime
        if (freshVIN != vin || freshStatus !in listOf(1,2) || age < 0 || age > configuration.statusFreshnessMillis) throw ProvisioningFailure("fresh-download-status-required")
        check(attempts.length() < 50)
        freshVIN = null; freshStatus = null
        attempts.put(vin,"attempting"); session!!.put("stage","downloading")
        try {
            persist()
            val payload = clearPayload(request("31",targetParameters().put("vin",vin)))
            if (payload.getString("vin") != vin || userString(payload.get("userid")) != credentials.dtspUserId) throw ProvisioningFailure("download-binding-mismatch")
            if (payload.has("deviceId") && payload.getString("deviceId") != identity.deviceId) throw ProvisioningFailure("recipient-mismatch")
            val material = AuthorizedMaterial.fromDownload(payload,vin,credentials.phone,identity,java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'",java.util.Locale.US).apply { timeZone=java.util.TimeZone.getTimeZone("UTC") }.format(java.util.Date(nowMillis())))
            materialStore.saveNew(material,identity,vin,credentials.phone)
            attempts.put(vin,"saved"); session!!.put("stage","saved"); persist(); Status("saved")
        } catch (error: Exception) { failure(vin,error); throw safe(error) }
    }
    private fun ready(vin: String) {
        require(validVIN(vin))
        val encoded = storage.load("provisioning-session") ?: throw ProvisioningFailure("not-initialized")
        val latest = try { JSONObject(strictUTF8(encoded)) } finally { encoded.fill(0) }
        if (latest.getString("binding") != binding) throw ProvisioningFailure("binding-mismatch")
        session = latest
        if (session?.optBoolean("initialized") != true || session!!.getString("authorization").isEmpty()) throw ProvisioningFailure("not-initialized")
    }
    private fun targetParameters() = JSONObject().put("deviceId",identity.deviceId).put("taUUID",identity.taUUID).put("teeUUID",identity.teeUUID)
        .put("system",configuration.system).put("model",configuration.model).put("brand",configuration.brand)
    private fun persist() { storage.save("provisioning-session",session!!.toString().toByteArray(Charsets.UTF_8)) }
    private fun failure(vin: String?, error: Exception) {
        val stage = if (error is ProvisioningFailure && (error.kind.startsWith("business-") || error.kind.startsWith("http-4"))) "rejected" else "uncertain"
        session?.put("stage",stage)
        if (vin != null) session?.getJSONObject("attempts")?.put(vin,stage)
        persist()
    }
    private fun safe(error: Exception) = if (error is ProvisioningFailure) error else ProvisioningFailure("uncertain")
    private fun request(op: String, parameters: JSONObject, publicData: JSONObject? = null): JSONObject {
        check(op in listOf("00","35","31","37"))
        val body = JSONObject().put("operation",op).put("parameters",cipher.encrypt(parameters.toString().toByteArray(Charsets.UTF_8)))
        if (publicData != null) body.put("publicData",publicData)
        val millis = nowMillis()
        val headers = linkedMapOf("Content-type" to "application/json","Service-Type" to "vck.service","User-Agent" to "vck.product.1.0",
            "App-Token" to credentials.sdkToken,"CompanyId" to "1","App-Session" to "0000","AppId" to configuration.appId,
            "Cookie" to "userid=${credentials.dtspUserId}; usersig=${credentials.sdkToken}",
            "X-Ingeek-RootId" to "default$millis-${credentials.dtspUserId}-${millis/3600000}-${java.security.SecureRandom().nextInt(100)}",
            "X-Ingeek-UserId" to credentials.dtspUserId,"X-Ingeek-DeviceId" to identity.deviceId,"X-Ingeek-Date" to "0",
            "X-Ingeek-Color" to "orange","Nonce" to "0","Signature" to "0","X-Ingeek-SDK-Version" to "3.0.9")
        if (op != "00") headers["Authorization"] = session!!.getString("authorization")
        val response = try { transport.request(configuration.endpoint,headers,body.toString().toByteArray(Charsets.UTF_8)) } catch (_: Exception) { throw ProvisioningFailure("transport-uncertain") }
        response.headers.entries.firstOrNull { it.key.equals("Authorization",ignoreCase=true) }?.value?.takeIf { it.isNotEmpty() }?.let { authorization ->
            require(authorization.length <= 8192 && authorization.none { it == '\r' || it == '\n' })
            session!!.put("authorization",authorization); persist()
        }
        if (response.body.size > 131072) throw ProvisioningFailure("response-too-large")
        if (response.status != 200) throw ProvisioningFailure("http-${response.status}")
        val envelope = JSONObject(strictUTF8(response.body))
        val code = integer(envelope.get("code"))
        if (code != 0) throw ProvisioningFailure("business-$code")
        return envelope
    }
    private fun clearPayload(response: JSONObject) = JSONObject(strictUTF8(cipher.decrypt(response.getJSONObject("data").getString("resData"))))
    private fun integer(value: Any): Int {
        val text = value.toString()
        if (value is Boolean || !text.matches(Regex("-?[0-9]+"))) throw ProvisioningFailure("malformed-integer")
        return text.toIntOrNull() ?: throw ProvisioningFailure("malformed-integer")
    }
    private fun userString(value: Any): String = when (value) {
        is String -> value
        is Number -> integer(value).toString()
        else -> throw ProvisioningFailure("malformed-user")
    }
}
