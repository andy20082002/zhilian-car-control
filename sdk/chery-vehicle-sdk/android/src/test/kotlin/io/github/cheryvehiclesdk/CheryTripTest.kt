package io.github.cheryvehiclesdk

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.net.URI

class CheryTripTest {
    private fun vector()=JSONObject(javaClass.getResourceAsStream("/trip_vectors.json")!!.bufferedReader().use{it.readText()})
    private data class Call(val method: String,val url: String,val headers: Map<String,String>,val body: JSONObject?)
    private class Fake(replies: List<HTTPResponse>): HTTPTransport {
        private val replies=replies.toMutableList();val calls=mutableListOf<Call>()
        override fun request(method: String,url: String,headers: Map<String,String>,body: String?,timeoutMillis: Int): HTTPResponse {
            calls.add(Call(method,url,headers.toMap(),body?.let{JSONObject(it)}))
            if(replies.isEmpty())throw CheryException("transport");return replies.removeAt(0)
        }
    }
    private fun reply(value: JSONObject)=HTTPResponse(200,value.toString())
    private fun car(vin: String,platform: Any)=JSONObject().put("vin",vin).put("platform",platform).put("tripSwitchStatus",0)
    private fun cars(rows: JSONArray)=reply(JSONObject().put("status",200).put("data",rows))
    private fun config(): Config = Config.fromJson(File("src/main/assets/protocol_defaults.json").readText()).also {
        it.values.put("ntsp_base","https://trip.example.invalid").put("ntsp_app_secret","synthetic-trip-signing")
    }
    private fun client(http: Fake, dtspUser: Boolean=false): CheryClient {
        val client=CheryClient(config(),http)
        val sdk=JSONObject().put("sdk_token","synthetic-sdk-trip").put("userId","synthetic-ntsp-user")
        if(dtspUser)sdk.put("dtspUserId","synthetic-dtsp-user")
        client.importSession(Session(app=JSONObject().put("accessToken","synthetic-app-trip"),sdk=sdk));return client
    }
    private val routes=mapOf("tripRecordState" to "/asd/v1/vehicle/drive/record/state","lastTrip" to "/asd/v1/vehicle/drive/record/last",
        "lastTripDetail" to "/asd/v1/vehicle/drive/record/last/detail","tripRecords" to "/asd/v1/vehicle/drive/record")
    private val vectorKeys=mapOf("tripRecordState" to "state","lastTrip" to "last","lastTripDetail" to "detail","tripRecords" to "week")
    private fun read(client: CheryClient,name: String,vin: String?=null): Any?=when(name) {
        "tripRecordState"->client.tripRecordState(vin);"lastTrip"->client.lastTrip(vin);"lastTripDetail"->client.lastTripDetail(vin);else->client.tripRecords(vin)
    }
    @Test fun NTSPRoutesHaveOnlyBoundVINAndNormalSDKSignature() {
        val v=vector();val vin=v.getString("vin");val ntsp=v.getJSONObject("ntsp")
        for(platform in listOf<Any>("0",0,0.0))for((name,path) in routes) {
            val key=vectorKeys.getValue(name);val raw=ntsp.getJSONObject("data").get(key)
            assertEquals(path,ntsp.getJSONObject("routes").getString(key))
            val http=Fake(listOf(cars(JSONArray().put(car(vin,platform))),reply(JSONObject().put("code","000000").put("body",raw))));val client=client(http)
            assertEquals(raw.toString(),read(client,name,vin).toString());assertEquals(2,http.calls.size)
            assertEquals("GET",http.calls[0].method);assertEquals("/web/chery/car-service/v2/car-manage/list",URI(http.calls[0].url).path)
            val call=http.calls[1];val body=call.body!!;assertEquals("POST",call.method);assertEquals("trip.example.invalid",URI(call.url).host);assertEquals(path,URI(call.url).path)
            assertEquals(setOf("vin"),body.keys().asSequence().toSet());assertEquals(ntsp.getJSONObject("request").getString("vin"),body.getString("vin"))
            assertEquals("synthetic-sdk-trip",call.headers["Authorization"]);assertEquals("synthetic-ntsp-user",call.headers["userId"]);assertFalse(call.headers.containsKey("access_token"))
            assertEquals(ProtocolCrypto.sign(body,"synthetic-trip-signing",call.headers.getValue("nonce"),call.headers.getValue("timestamp"),config().get("brand")),call.headers["sign"])
            assertEquals("application/json",call.headers["Content-Type"])
        }
    }
    @Test fun rawObjectsArraysNullAndJSONStringBodiesRemainOriginal() {
        val vin=vector().getString("vin")
        val shapes=listOf(JSONObject().put("raw",JSONArray().put(1).put("point")),JSONArray().put(JSONObject().put("distance","native-unit")),JSONObject.NULL)
        for(raw in shapes)for(asString in listOf(false,true)) {
            val body=if(asString)raw.toString() else raw
            val http=Fake(listOf(cars(JSONArray().put(car(vin,0))),reply(JSONObject().put("code","000000").put("body",body))));val client=client(http)
            val result=client.tripRecords()
            if(raw==JSONObject.NULL)assertNull(result) else assertEquals(raw.toString(),result.toString())
            assertEquals(2,http.calls.size)
        }
    }
    @Test fun unsupportedPlatformsAndDTSPWeekNeverFallback() {
        val vin=vector().getString("vin")
        for(platform in listOf<Any>("2",2,JSONObject.NULL,false,true,"garbage",3))for(name in routes.keys) {
            val http=Fake(listOf(cars(JSONArray().put(car(vin,platform)))));val client=client(http,true)
            assertEquals("unsupported",assertThrows(CheryException::class.java){read(client,name,vin)}.kind);assertEquals(1,http.calls.size)
        }
        for(platform in listOf<Any>("1",1,1.0)) {
            val http=Fake(listOf(cars(JSONArray().put(car(vin,platform)))));val client=client(http,true)
            assertEquals("unsupported",assertThrows(CheryException::class.java){client.tripRecords(vin)}.kind);assertEquals(1,http.calls.size)
        }
    }
    @Test fun bindingRequiresOneCurrentAccountVehicle() {
        val vin=vector().getString("vin")
        for(rows in listOf(JSONArray(),JSONArray().put(car("LVVTEST0000000002",0)),JSONArray().put(car(vin,0)).put(car(vin,0)))) {
            val http=Fake(listOf(cars(rows)));val client=client(http)
            assertThrows(IllegalArgumentException::class.java){client.tripRecords(vin)};assertEquals(1,http.calls.size)
        }
    }
    @Test fun NTSPBusinessAndTransportErrorsNeverRetryOrCallWrites() {
        val vin=vector().getString("vin")
        for(name in routes.keys) {
            val http=Fake(listOf(cars(JSONArray().put(car(vin,0))),reply(JSONObject().put("code","A00088").put("msg","synthetic refusal"))));val client=client(http,true)
            val error=assertThrows(CheryException::class.java){read(client,name,vin)};assertEquals("business",error.kind);assertEquals("A00088",error.code)
            assertEquals(2,http.calls.size);assertEquals(routes[name],URI(http.calls[1].url).path)
        }
        for(failure in listOf(HTTPResponse(503,""),HTTPResponse(200,"not-json"))) {
            val http=Fake(listOf(cars(JSONArray().put(car(vin,0))),failure));val client=client(http)
            assertThrows(Exception::class.java){client.tripRecords(vin)};assertEquals(2,http.calls.size)
        }
    }
    @Test fun oneDayTripsPreservesAllRowsAndUsesPlatformSpecificDateFields() {
        val v=vector();val vin=v.getString("vin");val n=v.getJSONObject("ntsp");val day=n.getString("day");val raw=n.getJSONObject("data").getJSONObject("day")
        for(platform in listOf(0,1)) {
            val payload=if(platform==0)JSONObject().put("code","000000").put("body",raw) else JSONObject().put("resultCode","200").put("data",raw)
            val http=Fake(listOf(cars(JSONArray().put(car(vin,platform))),reply(payload)));val client=client(http,true)
            assertEquals(raw.toString(),client.oneDayTrips(day,vin).toString());assertEquals(2,http.calls.size)
            val call=http.calls[1]
            val body=if(platform==0)call.body!! else JSONObject(call.body!!.getString("data"))
            val expected=n.getJSONObject(if(platform==0)"day_request" else "dtsp_day_request")
            assertEquals(expected.toString(),body.toString())
            assertEquals(if(platform==0)n.getJSONObject("routes").getString("day") else "/cheryAppData/vehicleTripRecord/oneDay",URI(call.url).path)
        }
        val invalid=n.getJSONArray("invalid_days")
        for(i in 0 until invalid.length()) {
            val http=Fake(emptyList());val client=client(http)
            assertThrows(IllegalArgumentException::class.java){client.oneDayTrips(invalid.getString(i),vin)}
            assertTrue(http.calls.isEmpty())
        }
    }
    @Test fun existingDTSPThreeRequestsAreUnchangedIncludingNumericPlatform() {
        val vin=vector().getString("vin")
        for(platform in listOf<Any>("1",1,1.0))for((name,leaf) in mapOf("tripRecordState" to "switchData","lastTrip" to "lastTime","lastTripDetail" to "lastTimeDetailed")) {
            val raw=JSONObject().put("points",JSONArray())
            val http=Fake(listOf(cars(JSONArray().put(car(vin,platform))),reply(JSONObject().put("resultCode","200").put("data",raw))));val client=client(http,true)
            assertEquals(raw.toString(),read(client,name,vin).toString());assertEquals(2,http.calls.size)
            val call=http.calls[1];assertEquals("/cheryAppData/vehicleTripRecord/"+leaf,URI(call.url).path)
            val data=JSONObject(call.body!!.getString("data"));assertEquals(vin,data.getString("vin"));assertEquals(if(leaf=="switchData")2 else 1,data.length())
            if(leaf=="switchData")assertEquals("synthetic-dtsp-user",data.getString("userId"))
            assertEquals("synthetic-dtsp-user",call.headers["userId"]);assertEquals("synthetic-sdk-trip",call.headers["access_token"]);assertFalse(call.headers.containsKey("Authorization"))
        }
    }
}
