package io.github.cheryvehiclesdk

import org.json.JSONObject
import org.json.JSONArray
import java.util.UUID
import java.util.Base64
import java.security.MessageDigest

class ZhiyunException(val kind: String, val code: String = "", val serverMessage: String = "") : Exception("Zhiyun $kind${if(code.isEmpty()) "" else " ($code)"}")
class ZhiyunSession(val deviceId: String = UUID.randomUUID().toString().replace("-", ""), var globalId: String = "") {
    override fun toString() = "ZhiyunSession(<redacted>)"
    fun toJson(): String = JSONObject().put("protocol","zhiyun0300").put("version",1).put("device_id",deviceId).put("global_id",globalId).toString()
    companion object { fun fromJson(text: String): ZhiyunSession { val d=JSONObject(text); require(d.optString("protocol")=="zhiyun0300" && d.optInt("version")==1 && d.optString("device_id").isNotEmpty()); return ZhiyunSession(d.getString("device_id"),d.getString("global_id")) } }
}
class ZhiyunTicket(val vin: String, val sequence: String, val instruction: String) {
    override fun toString() = "ZhiyunTicket(<redacted>)"
    fun toJson(): String = JSONObject().put("vin",vin).put("sequence",sequence).put("instruction",instruction).toString()
    companion object { fun fromJson(text: String): ZhiyunTicket { val d=JSONObject(text); return ZhiyunTicket(d.getString("vin"),d.getString("sequence"),d.getString("instruction")) } }
}
class ZhiyunReceipt(val status: String, val result: String, val message: String, val state: JSONObject)
class ZhiyunCommand(val action: String, val minutes: Int=5, val temperature: Int=24, val airType: Int=1, val sunroofType: Int?=null) {
    fun wire(): Pair<String,JSONObject> {
        fun p(code: String,key: String,value: Int) = code to JSONObject().put(key,value)
        when(action) {
            "find_car" -> return "1101" to JSONObject()
            "lock" -> return p("1104","0002",0)
            "unlock" -> return p("1104","0002",1)
            "engine_off" -> return p("1103","0002",0)
            "trunk_unlock" -> return p("1106","0002",1)
            "window_open" -> return p("1107","3011",3)
            "window_vent" -> return p("1107","3011",1)
            "window_close" -> return p("1107","3011",0)
            "electric_tailgate_open" -> return p("1108","3023",1)
            "electric_tailgate_close" -> return p("1108","3023",0)
        }
        if(action in listOf("engine_on","air_on","air_temp")) {
            require(minutes in listOf(5,10,15))
            if(action=="engine_on") return "1103" to JSONObject().put("0002",1).put("300D",minutes)
        }
        if(action in listOf("air_on","air_temp","air_off")) {
            require(airType==1)
            if(action=="air_off") return "1105" to JSONObject().put("0002",0).put("3010",1).put("3001",0)
            require(temperature in 16..32)
            return "1105" to JSONObject().put("0002",1).put("3010",1).put("3001",temperature*10).put("300D",minutes)
        }
        if(action in listOf("sunroof_open","sunroof_vent","sunroof_close")) {
            val v=mapOf("sunroof_open" to 1,"sunroof_vent" to 2,"sunroof_close" to 0).getValue(action)
            val data=JSONObject().put("3017",v).put("3025",11)
            sunroofType?.let { require(it in listOf(0,1)); data.put("3026",it) }
            return "1109" to data
        }
        throw ZhiyunException("unsupported_command")
    }
}
/** Blocking API: call off the UI thread. No automatic control retry. */
class ZhiyunClient(session: ZhiyunSession=ZhiyunSession(), private val transport: HTTPTransport=NativeHTTPTransport()) {
    private val session=ZhiyunSession.fromJson(session.toJson())
    private var blocked=false
    private var ticket: ZhiyunTicket?=null
    override fun toString() = "ZhiyunClient(<redacted>)"
    @Synchronized fun exportSession()=ZhiyunSession.fromJson(session.toJson())
    @Synchronized fun outstandingTicket(): ZhiyunTicket?=ticket
    @Synchronized fun restoreTicket(t: ZhiyunTicket) { if(blocked) throw ZhiyunException("unresolved");require(t.vin.isNotEmpty()&&t.sequence.isNotEmpty());ticket=t;blocked=true }
    @Synchronized fun acknowledgeVehicleChecked() {blocked=false;ticket=null}
    private fun call(service: String,data: JSONObject,auth: Boolean=false): JSONObject {
        if(!auth && session.globalId.isEmpty()) throw ZhiyunException("authentication")
        val body=JSONObject().put("requestId",UUID.randomUUID().toString().replace("-", "")).put("version","0300").put("businessId","100").put("globalId",if(auth) "" else session.globalId).put("serviceType",service).put("data",data)
        val r=transport.request("POST","https://cloudrivechery.mychery.com/cheryT15/app/command.do",mapOf("Content-Type" to "application/json","Accept" to "application/json","User-Agent" to "Android Device"),body.toString(),65000)
        if(r.status!=200) throw ZhiyunException("http",r.status.toString())
        val value=try {JSONObject(r.body)} catch(e: Exception) {throw ZhiyunException("protocol")}
        if(value.opt("resultCode") !is String || value.optString("resultCode").isEmpty()) throw ZhiyunException("protocol")
        if(value.getString("resultCode")!="0200") {if(value.getString("resultCode")=="0406") session.globalId="";throw ZhiyunException("service",value.getString("resultCode"),value.optString("resultMsg"))}
        return value
    }
    private fun phone(v: String) {require(Regex("[0-9]{11}").matches(v))}
    private fun code(v: String) {require(Regex("[0-9]{4,8}").matches(v))}
    @Synchronized fun sendLoginCode(phone: String) {phone(phone);call("920",JSONObject().put("appName","0").put("telephone",phone).put("type","7"),true)}
    @Synchronized fun sendDeviceCode(phone: String) {phone(phone);call("107",JSONObject().put("appName","0").put("loginName",phone).put("loginMethod","2"),true)}
    @Synchronized fun verifyDevice(phone: String,code: String) {phone(phone);code(code);call("108",JSONObject().put("appName","0").put("loginName",phone).put("loginMethod","2").put("deviceId",session.deviceId).put("validateCode",code),true)}
    @Synchronized fun login(phone: String,code: String) {
        phone(phone);code(code);session.globalId=""
        call("921",JSONObject().put("telephone",phone).put("type","7").put("validateCode",code),true)
        val v=call("105",JSONObject().put("telephone",phone).put("validateCode",code).put("appName","0").put("appType","0").put("deviceId",session.deviceId).put("token",session.deviceId),true)
        val id=v.opt("globalId");if(id !is String||id.isEmpty()) throw ZhiyunException("protocol");session.globalId=id
    }
    @Synchronized fun vehicles(): JSONArray = call("900",JSONObject()).optJSONObject("data")?.optJSONArray("vehicleList") ?: throw ZhiyunException("protocol")
    /** Returns unchanged service 973 data. Never enables recording or converts points/units. */
    @Synchronized fun tripRecords(vin: String, searchDateId: String = ""): JSONObject {
        if (!Regex("[A-HJ-NPR-Z0-9]{17}").matches(vin) || searchDateId.length > 128 || searchDateId.any { it.code !in 33..126 }) throw ZhiyunException("invalid_input")
        val cars = vehicles()
        var matches = 0
        for (i in 0 until cars.length()) {
            val car = cars.optJSONObject(i) ?: throw ZhiyunException("protocol")
            if (car.opt("vin") == vin) matches++
        }
        if (matches != 1) throw ZhiyunException("invalid_input")
        val data = call("973",JSONObject().put("vin",vin).put("searchDateId",searchDateId)).optJSONObject("data") ?: throw ZhiyunException("protocol")
        val days = data.optJSONArray("dateList") ?: throw ZhiyunException("protocol")
        for (i in 0 until days.length()) {
            val day = days.optJSONObject(i) ?: throw ZhiyunException("protocol")
            if (day.has("list") && !day.isNull("list")) {
                val trips = day.optJSONArray("list") ?: throw ZhiyunException("protocol")
                for (j in 0 until trips.length()) if (trips.optJSONObject(j) == null) throw ZhiyunException("protocol")
            }
        }
        return data
    }
    @Synchronized fun vehicleState(vin: String): JSONObject {require(vin.isNotEmpty());return call("911",JSONObject().put("vin",vin)).optJSONObject("data") ?: throw ZhiyunException("protocol")}
    @Synchronized fun permissions(vin: String): JSONObject {
        if(vin.isBlank()) throw ZhiyunException("invalid_input")
        val cars=vehicles()
        val matches=(0 until cars.length()).mapNotNull { cars.optJSONObject(it) }.filter {it.optString("vin")==vin}
        if(matches.size!=1) throw ZhiyunException("invalid_input")
        val data=JSONObject().put("vin",vin)
        val flag=VehicleCapabilities.code(matches[0].opt("isBluetoothAuth"))
        if(flag=="0" || flag=="1") data.put("isBluetoothAuth",flag)
        return call("972",data).optJSONObject("data") ?: throw ZhiyunException("protocol")
    }
    @Synchronized fun submit(command: ZhiyunCommand,vin: String,credential: String,pin: String?=null): ZhiyunTicket {
        if(blocked) throw ZhiyunException("unresolved")
        val (instruction,paras)=command.wire();val data=JSONObject().put("vin",vin).put("instruction",instruction).put("paras",paras)
        when(credential) {
            "native_passwordless" -> data.put("passwordType","2")
            "numeric_pin" -> {require(pin!=null&&Regex("[0-9]+").matches(pin)); val hex=MessageDigest.getInstance("SHA-256").digest(pin.toByteArray(Charsets.UTF_8)).joinToString("") {"%02x".format(it)};data.put("passwordType","0").put("safePasswd",Base64.getEncoder().encodeToString(hex.toByteArray(Charsets.US_ASCII)))}
            else -> throw ZhiyunException("invalid_input")
        }
        val cars=vehicles();require(vin.isNotEmpty() && (0 until cars.length()).any {cars.getJSONObject(it).optString("vin")==vin})
        blocked=true
        val v=try {call("970",data)} catch(e: Exception) {if(e is ZhiyunException&&e.kind=="service") {blocked=false;throw e};throw ZhiyunException("uncertain")}
        val d=v.optJSONObject("data") ?: throw ZhiyunException("uncertain");val seq=d.opt("seq")
        if(d.optString("result")!="1"||seq !is String||seq.isEmpty()) throw ZhiyunException("uncertain")
        val t=ZhiyunTicket(vin,seq,instruction);ticket=t;return t
    }
    @Synchronized fun receipt(t: ZhiyunTicket): ZhiyunReceipt {
        val d=vehicleState(t.vin);val match=d.optString("vin")==t.vin&&d.optString("seq")==t.sequence
        val result=if(match) d.optString("result") else ""
        val status=when {result=="0" -> "succeeded"; result=="1" -> "failed"; result=="5" || (result=="4"&&t.instruction=="1109"&&d.optString("hasAsy")=="0") -> "requires_vehicle_confirmation";else -> "pending"}
        if(ticket?.toJson()==t.toJson() && status in listOf("succeeded","failed")) {blocked=false;ticket=null}
        return ZhiyunReceipt(status,result,if(match) d.optString("msg") else "",d)
    }
    fun waitForReceipt(t: ZhiyunTicket,deadlineMillis: Long=65000,intervalMillis: Long=5000): ZhiyunReceipt {
        require(deadlineMillis in 1..86400000 && intervalMillis in 1000..86400000)
        val end=System.nanoTime()+deadlineMillis*1000000
        while(true) {val r=receipt(t);if(r.status!="pending") return r;val left=(end-System.nanoTime())/1000000;if(left<=0) throw ZhiyunException("deadline");Thread.sleep(minOf(intervalMillis,left))}
    }
}
