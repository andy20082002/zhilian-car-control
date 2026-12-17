package io.github.cherycontrol

import io.github.cheryvehiclesdk.*
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URL

class VehicleServiceTest {
    private val vin = "LAAAAAAAAAAAAAAAA"
    private class Store: CredentialStore {
        val values = mutableMapOf<String,String>()
        var rejectTicket = false
        override fun read(name: String) = values[name]
        override fun write(name: String, value: String?) {
            if(name == "ticket" && rejectTicket) error("storage unavailable")
            if(value == null) values.remove(name) else values[name] = value
        }
    }
    private inner class Fake: HTTPTransport {
        var listRequests = 0
        var controls = 0
        var platform = 0
        var powerType = 3
        var failAuth = false
        var failBusiness = false
        var loseResponse = false
        var result = "0"
        var sequence = ""
        var wrongSequence = false
        var dtspCode="200"
        var dtspHTTP=200
        var controlTimeout=0
        var controlBody: JSONObject?=null
        var airType: Int?=null
        val tripCalls=mutableListOf<Pair<String,JSONObject>>()
        var tripCode="200"
        val tripData=JSONObject().put("points",org.json.JSONArray()).put("distance","unconverted-raw")
        var locationBody=JSONObject().put("vin",vin).put("latitude",31.2).put("longitude",121.5).put("coordinateSystem","GCJ-02")
        override fun request(method: String, url: String, headers: Map<String,String>, body: String?, timeoutMillis: Int): HTTPResponse {
            val path = URL(url).path
            if(path.endsWith("car-manage/list")) listRequests++
            if(failAuth) throw CheryException("authentication")
            if(failBusiness) throw CheryException("business","400")
            return when {
                path.endsWith("car-manage/list") -> HTTPResponse(200,"""{"status":200,"data":[{"vin":"$vin","platform":$platform,"powerType":$powerType,"airType":${airType ?: "null"}}]}""")
                path.endsWith("getVehicleConditionData") -> HTTPResponse(200,JSONObject().put("resultCode","200").put("data",locationBody).toString())
                path.startsWith("/cheryAppData/vehicleTripRecord/") -> {
                    tripCalls.add(path to JSONObject(JSONObject(body!!).getString("data")))
                    HTTPResponse(200,JSONObject().put("resultCode",tripCode).put("data",tripData).toString())
                }
                path.startsWith("/cheryAppControl/vehicleRemoteControl/") -> {
                    controls++;controlTimeout=timeoutMillis
                    controlBody=JSONObject(JSONObject(body!!).getString("data"))
                    if(dtspHTTP!=200) return HTTPResponse(dtspHTTP,"{}")
                    if(dtspCode!="200") return HTTPResponse(200,JSONObject().put("resultCode",dtspCode).put("resultMessage","请求参数格式不正确").toString())
                    if(loseResponse) throw CheryException("transport")
                    sequence="dtsp-sequence"
                    HTTPResponse(200,"""{"resultCode":"200","data":{"seq":"$sequence"}}""")
                }
                path.startsWith("/asc/") -> {
                    controls++
                    sequence = JSONObject(body!!).getString("seq")
                    if(loseResponse) throw CheryException("transport")
                    HTTPResponse(200,"""{"code":"A00079"}""")
                }
                path.endsWith("vehicle/location") -> HTTPResponse(200,JSONObject().put("code","000000").put("body",locationBody).toString())
                path.endsWith("control/result") -> HTTPResponse(200,"""{"code":"000000","body":{"content":{"vin":"$vin","data":{"seq":"${if(wrongSequence) "wrong" else sequence}","result":"$result"}}}}""")
                else -> throw AssertionError("Unexpected request: $path")
            }
        }
    }
    private fun store() = Store().apply {
        values["session"] = Session("00000000000", app=JSONObject().put("accessToken","synthetic-app"), sdk=JSONObject().put("sdk_token","synthetic-sdk").put("userId","synthetic-user").put("dtspUserId","synthetic-dtsp")).toJson()
    }
    private fun service(store: Store, fake: Fake): VehicleService {
        val json = javaClass.classLoader!!.getResourceAsStream("protocol_defaults.json")!!.bufferedReader().use { it.readText() }
        return VehicleService(store,Config.fromJson(json),fake).apply { assertTrue(restore()) }
    }
    @Test fun startupUsesFreshListForPresentationAndRetainsSdkVehicleCheck() {
        val transport=Fake().apply { platform=1 }
        val gateway=service(store(),transport)
        assertEquals(0,transport.listRequests)
        val car=gateway.vehicles().single()
        val state=gateway.stateAfterListing(car)
        assertEquals("dtsp",state.getString("_healthProtocol"))
        assertEquals(2,transport.listRequests)
        assertThrows(IllegalArgumentException::class.java) {
            gateway.stateAfterListing(JSONObject(car.toString()).put("vin","LBBBBBBBBBBBBBBBB"))
        }
        assertEquals(0,transport.controls)
    }

    @Test fun restartAndLogoutKeepOriginalTicketAndBlockResubmission() {
        val store = store(); val fake = Fake(); val first = service(store,fake)
        first.submit(Action.LOCK,vin,24,10)
        val original = first.pending!!
        val restored = service(store,fake)
        assertEquals(original,restored.pending)
        assertThrows(IllegalStateException::class.java) { restored.submit(Action.UNLOCK,vin,24,10) }
        assertEquals(1,fake.controls)
        restored.logout()
        assertEquals(original,restored.pending)
        assertNotNull(store.read("ticket"))
        assertNull(store.read("session"))
    }
    @Test fun failedJournalNeverSendsControl() {
        val store = store(); val fake = Fake(); val service = service(store,fake)
        store.rejectTicket = true
        assertThrows(IllegalStateException::class.java) { service.submit(Action.LOCK,vin,24,10) }
        assertEquals(0,fake.controls)
    }
    @Test fun lostResponseAndMismatchedReceiptKeepTicketUntilFinalMatchingResult() {
        val store = store(); val fake = Fake().apply { loseResponse=true }; val service = service(store,fake)
        assertThrows(CheryException::class.java) { service.submit(Action.LOCK,vin,24,10) }
        val original = service.pending!!
        assertEquals(fake.sequence,original.seq)
        assertEquals("pending",service.receipt(false).status)
        fake.result="5"; fake.wrongSequence=true
        assertEquals("pending",service.receipt(false).status)
        assertEquals(original,service.pending)
        fake.wrongSequence=false
        assertEquals("success",service.receipt(false).status)
        assertNull(service.pending)
        assertNull(store.read("ticket"))
        assertEquals(1,fake.controls)
    }
    @Test fun dtspPlaceholderPersistsAndNeverQueriesWithoutServerSequence() {
        val store=store();val fake=Fake().apply {platform=1;loseResponse=true};val first=service(store,fake)
        assertThrows(CheryException::class.java) {first.submit(Action.LOCK,vin,24,10)}
        val restored=service(store,fake)
        assertEquals(1,restored.pending!!.platform);assertEquals("",restored.pending!!.seq)
        assertThrows(PendingReceiptUnavailable::class.java) {restored.receipt(false)}
        assertEquals(1,fake.controls)
        restored.dismissPending(restored.pending!!)
        assertNull(restored.pending);assertEquals(1,fake.controls)
    }
    @Test fun authExpiryClearsOnlySessionAndKeepsPendingWhileOrdinary400DoesNotLogout() {
        val store=store();val fake=Fake();val s=service(store,fake)
        s.submit(Action.LOCK,vin,24,10);val pending=s.pending
        fake.failBusiness=true
        assertThrows(CheryException::class.java) {s.vehicles()};assertNotNull(store.read("session"))
        fake.failBusiness=false;fake.failAuth=true
        assertThrows(SessionExpiredException::class.java) {s.receipt(false)}
        assertNull(store.read("session"));assertEquals(pending,s.pending);assertNotNull(store.read("ticket"))
    }
    @Test fun onlyExactCapturedPendingCanBeDismissedAndLegacyDefaultsNTSP() {
        val store=store();val fake=Fake();val s=service(store,fake);s.submit(Action.LOCK,vin,24,10)
        assertThrows(IllegalStateException::class.java) {s.dismissPending(s.pending!!.copy(seq="other"))}
        assertNotNull(s.pending)
        val j=JSONObject(store.read("ticket")!!);j.remove("platform")
        assertEquals(0,VehicleService.decodeTicket(j.toString()).platform)
        s.dismissPending(s.pending!!);assertNull(store.read("ticket"))
    }

    @Test fun dtspWakeupRejectionKeepsLoginClearsMarkerAndNeverRetries() {
        val store=store();val fake=Fake().apply {platform=1;dtspCode="616"};val s=service(store,fake)
        val e=assertThrows(DTSPWakeupException::class.java) {s.submit(Action.START,vin,24,10)}
        assertTrue(VehicleService.message(e).contains("唤醒失败"));assertTrue(VehicleService.message(e).contains("616"))
        assertNotNull(store.read("session"));assertNull(s.pending);assertNull(store.read("ticket"));assertEquals(1,fake.controls);assertTrue(fake.controlTimeout>=60000)
    }
    @Test fun dtspBusiness401AndHTTP401HaveDifferentJournalAndLoginOutcomes() {
        for(http in listOf(false,true)) {val store=store();val fake=Fake().apply {platform=1;if(http) dtspHTTP=401 else dtspCode="401"};val s=service(store,fake)
            if(http) {assertThrows(SessionExpiredException::class.java) {s.submit(Action.START,vin,24,10)};assertNull(store.read("session"));assertNotNull(s.pending);assertNotNull(store.read("ticket"))}
            else {val e=assertThrows(DTSPParameterException::class.java) {s.submit(Action.START,vin,24,10)};assertTrue(VehicleService.message(e).contains("请求参数格式不正确"));assertNotNull(store.read("session"));assertNull(s.pending)}
            assertEquals(1,fake.controls)
        }
    }
    @Test fun dtspClimateUsesOnlyThisVehiclesAdvertisedAirType() {
        val store=store();val fake=Fake().apply {platform=1;airType=1};val s=service(store,fake);s.submit(Action.AIR_ON,vin,24,10)
        assertEquals(1,fake.controlBody!!.getInt("airType"));assertEquals(1,fake.controlBody!!.getInt("airState"));assertEquals("24",fake.controlBody!!.getString("airTemperature"));assertEquals("10",fake.controlBody!!.getString("airTime"));assertEquals(1,fake.controls)
    }
    @Test fun failedSMSLoginPreservesPreviousSessionAndRedactsSubmittedCode() {
        val store=store();val before=store.read("session")
        val json=javaClass.classLoader!!.getResourceAsStream("protocol_defaults.json")!!.bufferedReader().use {it.readText()}
        val transport=HTTPTransport {_,url,_,_,_->assertTrue(URL(url).path.endsWith("mobile-code-login"));HTTPResponse(200,"""{"status":999,"message":"verificationCode=001234 mobile=00000000000 已失效"}""")}
        val s=VehicleService(store,Config.fromJson(json),transport);assertTrue(s.restore())
        val e=assertThrows(LoginRequestFailure::class.java) {s.login("00000000000","001234",true)}
        assertTrue(VehicleService.message(e).contains("已失效"));assertFalse(e.message!!.contains("001234"));assertFalse(e.message!!.contains("00000000000"));assertEquals(before,store.read("session"))
    }
    @Test fun requestingSMSDoesNotReplaceOldSessionAndHidesPhone() {
        val store=store();val before=store.read("session");val json=javaClass.classLoader!!.getResourceAsStream("protocol_defaults.json")!!.bufferedReader().use {it.readText()}
        val s=VehicleService(store,Config.fromJson(json),HTTPTransport {_,_,_,_,_->HTTPResponse(200,"""{"status":999,"message":"00000000000 获取验证码被拒绝"}""")})
        assertTrue(s.restore());val e=assertThrows(LoginRequestFailure::class.java) {s.sms("00000000000",null)};assertFalse(e.message!!.contains("00000000000"));assertEquals(before,store.read("session"))
    }

    @Test fun configuredControlUsesOriginalDurableJournalAndBlocksDuplicate() {
        val store=store();val fake=Fake();fake.loseResponse=true
        val first=service(store,fake)
        val control=ConfiguredControl(title="空调",action="air",parameters=JSONObject().put("airControlType","1").put("temperature","24").put("times","10"))
        try {first.submitConfigured(control,vin);fail()} catch(_: Exception) {}
        assertEquals(1,fake.controls);assertNotNull(first.pending)
        val restored=service(store,fake);assertEquals(first.pending,restored.pending)
        try {restored.submitConfigured(control,vin);fail()} catch(_: IllegalStateException) {}
        assertEquals(1,fake.controls)
    }
    @Test fun rejectsConfiguredWrongPlatformBeforeWritingOrSending() {
        val store=store();val fake=Fake();fake.platform=1
        val first=service(store,fake)
        try {first.submitConfigured(ConfiguredControl(title="座椅",action="seat"),vin);fail()} catch(_: IllegalArgumentException) {}
        assertNull(first.pending);assertEquals(0,fake.controls)
    }
    @Test fun mapReadUsesOriginalVehicleScopeAndNeverSendsControl() {
        val store=store();val fake=Fake();val v=service(store,fake)
        val point=v.mapLocation(vin);assertEquals(VehicleCoordinateSystem.GCJ02,point.system);assertEquals(31.2,point.latitude,0.0);assertEquals(0,fake.controls);assertNull(v.pending)
        fake.locationBody.put("vin","LVTDEMA1234567890")
        assertThrows(IllegalArgumentException::class.java) {v.mapLocation(vin)};assertEquals(0,fake.controls)
    }
    @Test fun pureElectricEngineRejectedBeforeTicketOrControlWrite() {
        val store=store();val fake=Fake().apply {powerType=1};val v=service(store,fake)
        assertEquals("electric",v.vehicles().single().getString("powertrain"))
        for(a in listOf(Action.START,Action.STOP)) assertThrows(IllegalStateException::class.java) {v.submit(a,vin,24,10)}
        assertThrows(IllegalStateException::class.java) {v.submitConfigured(ConfiguredControl(title="启动",action="engine",parameters=JSONObject().put("controlType","1").put("times",15)),vin)}
        assertEquals(0,fake.controls);assertNull(v.pending);assertNull(store.read("ticket"));assertTrue(v.restore())
    }

    @Test fun dtspTripDataUsesOnlyReadRoutesAndBoundSessionUser() {
        val store=store();val fake=Fake().apply {platform=1};val v=service(store,fake)
        val keys=listOf("driveState","driveLast","driveDetail")
        val leaves=listOf("switchData","lastTime","lastTimeDetailed")
        keys.forEachIndexed {i,key->
            val value=v.readData(key,vin) as JSONObject
            assertEquals("unconverted-raw",value.getString("distance"));assertEquals(0,value.getJSONArray("points").length())
            val (path,body)=fake.tripCalls.last();assertEquals("/cheryAppData/vehicleTripRecord/"+leaves[i],path);assertEquals(vin,body.getString("vin"))
            assertEquals(if(i==0) 2 else 1,body.length());if(i==0) assertEquals("synthetic-dtsp",body.getString("userId"))
        }
        assertEquals(3,fake.tripCalls.size);assertEquals(0,fake.controls);assertNull(v.pending);assertNull(store.read("ticket"))
    }
    @Test fun dtspUnsupportedHistoryExtraFiltersAndWrongVehicleNeverQueryTrips() {
        val fake=Fake().apply {platform=1};val v=service(store(),fake)
        for(key in listOf("driveRecords","driveDay","location","charge")) assertThrows(IllegalStateException::class.java) {v.readData(key,vin)}
        for(key in VehicleData.dtspTrips) {
            for(params in listOf(JSONObject().put("userId","other"),JSONObject().put("date","2026-11-30"),JSONObject().put("vin","other"),JSONObject().put("seq","other"))) assertThrows(IllegalArgumentException::class.java) {v.readData(key,vin,params)}
            assertThrows(IllegalStateException::class.java) {v.readData(key,"LBBBBBBBBBBBBBBBB")}
        }
        assertTrue(fake.tripCalls.isEmpty());assertEquals(0,fake.controls)
        assertEquals(listOf("state","permissions","driveState","driveLast","driveDetail"),VehicleData.keys("1"))
        assertTrue(VehicleData.keys("0").containsAll(listOf("driveDay","driveRecords")));assertEquals(listOf("state","permissions"),VehicleData.keys("zhiyun"));assertTrue(VehicleData.keys("unsupported").isEmpty())
    }
    @Test fun serverTripDenialDoesNotRetryOrChangePendingTicket() {
        val store=store();val fake=Fake().apply {platform=1;tripCode="403"};val v=service(store,fake)
        v.submit(Action.LOCK,vin,24,10);val ticket=v.pending
        val error=assertThrows(CheryException::class.java) {v.readData("driveDetail",vin)}
        assertEquals("business",error.kind);assertEquals(1,fake.tripCalls.size);assertEquals(ticket,v.pending);assertTrue(v.restore());assertEquals(1,fake.controls)
    }
    @Test fun dtspLocationReadsCoordinatesFromStateWithoutControlOrNTSPFallback() {
        val store=store()
        val fake=Fake().apply {platform=1}
        val service=service(store,fake)
        assertEquals(31.2,service.mapLocation(vin).latitude,0.0)
        assertEquals(0,fake.controls)
        fake.locationBody.put("latitude",0).put("longitude",0)
        assertThrows(IllegalArgumentException::class.java) {service.mapLocation(vin)}
        assertEquals(0,fake.controls)
    }
}
