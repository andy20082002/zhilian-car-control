package io.github.cheryvehiclesdk

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ZhiyunTripTest {
    private fun vector() = JSONObject(javaClass.getResourceAsStream("/trip_vectors.json")!!.bufferedReader().use { it.readText() })
    private data class Call(val method: String,val url: String,val headers: Map<String,String>,val body: JSONObject,val timeout: Int)
    private class Fake(responses: List<HTTPResponse?>): HTTPTransport {
        private val responses=responses.toMutableList()
        val calls=mutableListOf<Call>()
        override fun request(method: String,url: String,headers: Map<String,String>,body: String?,timeoutMillis: Int): HTTPResponse {
            calls.add(Call(method,url,headers.toMap(),JSONObject(body!!),timeoutMillis))
            if(responses.isEmpty())throw CheryException("transport")
            return responses.removeAt(0) ?: throw CheryException("transport")
        }
    }
    private fun assertJSON(expected: Any?, actual: Any?) {
        when(expected) {
            is JSONObject -> {
                assertTrue(actual is JSONObject)
                actual as JSONObject
                assertEquals(expected.keys().asSequence().toSet(),actual.keys().asSequence().toSet())
                expected.keys().forEach { assertJSON(expected.get(it),actual.get(it)) }
            }
            is JSONArray -> {
                assertTrue(actual is JSONArray)
                actual as JSONArray
                assertEquals(expected.length(),actual.length())
                for(i in 0 until expected.length())assertJSON(expected.get(i),actual.get(i))
            }
            else -> assertEquals(expected,actual)
        }
    }
    private fun reply(value: JSONObject)=HTTPResponse(200,value.toString())
    private fun success(data: Any)=reply(JSONObject().put("resultCode","0200").put("data",data))
    private fun vehicles(rows: JSONArray)=success(JSONObject().put("vehicleList",rows))
    private fun client(http: Fake,v: JSONObject)=ZhiyunClient(ZhiyunSession("synthetic-trip-device",v.getJSONObject("zhiyun").getString("global_id")),http)
    @Test fun sharedRequestsBindingAndOriginalData() {
        val v=vector();val z=v.getJSONObject("zhiyun");val vin=v.getString("vin")
        for(request in listOf(z.getJSONObject("default_request"),z.getJSONObject("cursor_request"))) {
            val http=Fake(listOf(vehicles(JSONArray().put(z.getJSONObject("vehicle"))),success(z.getJSONObject("data"))))
            val client=client(http,v);assertTrue(http.calls.isEmpty())
            val result=if(request.getString("searchDateId").isEmpty())client.tripRecords(vin) else client.tripRecords(vin,request.getString("searchDateId"))
            assertJSON(z.getJSONObject("data"),result);assertFalse(result.has("globalId"))
            assertEquals(2,http.calls.size);assertEquals(listOf("900","973"),http.calls.map{it.body.getString("serviceType")})
            assertEquals(0,http.calls[0].body.getJSONObject("data").length());assertJSON(request,http.calls[1].body.getJSONObject("data"))
            assertEquals(setOf("requestId","version","businessId","globalId","serviceType","data"),http.calls[1].body.keys().asSequence().toSet())
            assertNotEquals(http.calls[0].body.getString("requestId"),http.calls[1].body.getString("requestId"))
            for(call in http.calls) {
                assertEquals("POST",call.method);assertEquals("https://cloudrivechery.mychery.com/cheryT15/app/command.do",call.url)
                assertEquals(mapOf("Content-Type" to "application/json","Accept" to "application/json","User-Agent" to "Android Device"),call.headers)
                assertEquals(65000,call.timeout);assertEquals("0300",call.body.getString("version"));assertEquals("100",call.body.getString("businessId"))
                assertEquals(z.getString("global_id"),call.body.getString("globalId"));assertTrue(Regex("[a-fA-F0-9]{32}").matches(call.body.getString("requestId")))
            }
        }
    }
    @Test fun invalidVINAndCursorNeverSendHTTP() {
        val v=vector();val vin=v.getString("vin");val http=Fake(emptyList());val client=client(http,v)
        for(value in listOf("",vin.lowercase(),"A".repeat(16),"A".repeat(18),"LAAAAAAAAAAAAAAAI","LAAAAAAAAAAAAAAAQ","LAAAAAAAAAAAAAAAO","LAAAAAAAAAAAAAAAé")) {
            assertEquals("invalid_input",assertThrows(ZhiyunException::class.java){client.tripRecords(value)}.kind)
        }
        for(cursor in listOf("space cursor","\n","\u007f","é","x".repeat(129))) {
            assertEquals("invalid_input",assertThrows(ZhiyunException::class.java){client.tripRecords(vin,cursor)}.kind)
        }
        assertTrue(http.calls.isEmpty())
        val restored=ZhiyunClient(client.exportSession(),http);restored.exportSession();assertTrue(http.calls.isEmpty())
    }
    @Test fun missingDuplicateAndMalformedListStopBefore973() {
        val v=vector();val vin=v.getString("vin");val car=v.getJSONObject("zhiyun").getJSONObject("vehicle")
        for(rows in listOf(JSONArray(),JSONArray().put(JSONObject().put("vin","LVVTEST0000000002")),JSONArray().put(car).put(car))) {
            val http=Fake(listOf(vehicles(rows)));val client=client(http,v)
            assertEquals("invalid_input",assertThrows(ZhiyunException::class.java){client.tripRecords(vin)}.kind)
            assertEquals(listOf("900"),http.calls.map{it.body.getString("serviceType")})
        }
        for(data in listOf(JSONObject.NULL,JSONArray(),JSONObject(),JSONObject().put("vehicleList",JSONObject.NULL),JSONObject().put("vehicleList",JSONObject()),JSONObject().put("vehicleList",JSONArray().put(JSONObject.NULL)))) {
            val http=Fake(listOf(success(data)));val client=client(http,v)
            assertEquals("protocol",assertThrows(ZhiyunException::class.java){client.tripRecords(vin)}.kind);assertEquals(1,http.calls.size)
        }
    }
    @Test fun emptyOptionalListsAndOpaquePointsArePreserved() {
        val v=vector();val z=v.getJSONObject("zhiyun")
        val data=mutableListOf(z.getJSONObject("valid_empty_data"),z.getJSONObject("valid_optional_lists"))
        for(points in listOf(JSONObject.NULL,"opaque-points",JSONObject().put("native",7),0,false)) {
            data.add(JSONObject().put("dateList",JSONArray().put(JSONObject().put("list",JSONArray().put(JSONObject().put("points",points))))))
        }
        for(value in data) {
            val car=JSONObject(z.getJSONObject("vehicle").toString()).put("is_tracks_open","0").put("tripSwitchStatus","0")
            val http=Fake(listOf(vehicles(JSONArray().put(car)),success(value)));val client=client(http,v)
            assertJSON(value,client.tripRecords(v.getString("vin"),"x".repeat(128)))
            assertEquals(listOf("900","973"),http.calls.map{it.body.getString("serviceType")})
        }
    }
    @Test fun sharedMalformedTripDataAlwaysFailsProtocol() {
        val v=vector();val z=v.getJSONObject("zhiyun");val malformed=z.getJSONArray("malformed_data")
        for(i in 0 until malformed.length()) {
            val http=Fake(listOf(vehicles(JSONArray().put(z.getJSONObject("vehicle"))),success(malformed.get(i))));val client=client(http,v)
            assertEquals("protocol",assertThrows(ZhiyunException::class.java){client.tripRecords(v.getString("vin"))}.kind);assertEquals(2,http.calls.size)
        }
    }
    @Test fun businessCodesRemainErrorsAnd0406RetiresSessionWithoutRetry() {
        val v=vector();val z=v.getJSONObject("zhiyun")
        for(code in listOf("0204","0838","0406"))for(stage in listOf(0,1)) {
            val error=reply(JSONObject().put("resultCode",code).put("resultMsg","synthetic trip refusal"))
            val http=Fake((if(stage==0)emptyList() else listOf(vehicles(JSONArray().put(z.getJSONObject("vehicle")))))+listOf(error));val client=client(http,v)
            val failure=assertThrows(ZhiyunException::class.java){client.tripRecords(v.getString("vin"))}
            assertEquals("service",failure.kind);assertEquals(code,failure.code);assertEquals("synthetic trip refusal",failure.serverMessage)
            assertEquals(stage+1,http.calls.size);assertEquals(if(code=="0406")"" else z.getString("global_id"),client.exportSession().globalId)
            if(code=="0406") {
                assertEquals("authentication",assertThrows(ZhiyunException::class.java){client.tripRecords(v.getString("vin"))}.kind)
                assertEquals(stage+1,http.calls.size)
            }
        }
    }
    @Test fun transportHTTPAndBrokenJSONNeverRetryOrCallWrites() {
        val v=vector();val z=v.getJSONObject("zhiyun")
        val errors=listOf(null,HTTPResponse(503,""),HTTPResponse(200,"not-json"),HTTPResponse(200,"[]"),HTTPResponse(200,"{\"data\":{}}"))
        for(error in errors)for(stage in listOf(0,1)) {
            val http=Fake((if(stage==0)emptyList() else listOf(vehicles(JSONArray().put(z.getJSONObject("vehicle")))))+listOf(error));val client=client(http,v)
            assertThrows(Exception::class.java){client.tripRecords(v.getString("vin"))}
            assertEquals(stage+1,http.calls.size);assertTrue(http.calls.all{it.body.getString("serviceType") in listOf("900","973")})
        }
        val http=Fake(emptyList());val client=ZhiyunClient(ZhiyunSession("synthetic-trip-device"),http)
        assertEquals("authentication",assertThrows(ZhiyunException::class.java){client.tripRecords(v.getString("vin"))}.kind);assertTrue(http.calls.isEmpty())
    }
    @Test fun everyExplicitReadRechecksBindingAndDoesNotCacheTrips() {
        val v=vector();val z=v.getJSONObject("zhiyun")
        val http=Fake(listOf(vehicles(JSONArray().put(z.getJSONObject("vehicle"))),success(z.getJSONObject("data")),vehicles(JSONArray())))
        val client=client(http,v);client.tripRecords(v.getString("vin"))
        assertEquals("invalid_input",assertThrows(ZhiyunException::class.java){client.tripRecords(v.getString("vin"))}.kind)
        assertEquals(listOf("900","973","900"),http.calls.map{it.body.getString("serviceType")})
    }
}
