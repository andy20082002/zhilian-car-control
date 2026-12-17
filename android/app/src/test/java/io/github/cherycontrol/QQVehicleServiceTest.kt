package io.github.cherycontrol

import io.github.cheryvehiclesdk.*
import org.json.JSONObject
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import java.net.URL

class QQVehicleServiceTest {
 private val vin="LAAAAAAAAAAAAAAAA"
 private class Store: CredentialStore {
  val values=mutableMapOf("session" to "chery-sentinel","zhiyun.session" to "zhiyun-sentinel")
  var rejectTicket=false
  override fun read(name: String)=values[name]
  override fun write(name: String,value: String?) {if(rejectTicket && name=="qq.ticket") error("disk failure");if(value==null) values.remove(name) else values[name]=value}
 }
 private inner class Fake: HTTPTransport {
  var loginHttp401=false;var empty=false;var lose=false;var deny=false;var loginDeny=false;var wrongVin=false;var loginPhone="00000000000"
  val paths=mutableListOf<String>();val writes=mutableListOf<JSONObject>();val authHeaders=mutableListOf<Map<String,String>>()
  var seq="";var sms=0
  override fun request(method: String,url: String,headers: Map<String,String>,body: String?,timeoutMillis: Int): HTTPResponse {
   val path=URL(url).path;paths.add(path);authHeaders.add(headers)
   fun reply(code: String,data: Any?,field: String="code")=HTTPResponse(200,JSONObject().put(field,code).put(if(field=="status") "data" else "data",data ?: JSONObject.NULL).toString())
   return when {
    path.endsWith("myCarList")->reply("0",JSONArray().apply {if(!empty) put(JSONObject().put("vinCode",vin).put("carName","QQ3测试车").put("carType",99))})
    path.endsWith("generateValidateCode")->reply("0",JSONObject().put("imageBase64","fixture-image"))
    path.endsWith("withImage")->{sms++;reply("0",null)}
    path.endsWith("loginWithBody2")->if(loginHttp401) HTTPResponse(401,"{}") else if(loginDeny) HTTPResponse(200,"""{"code":"500","msg":"00000000000 123456 failed"}""") else reply("0",JSONObject().put("token","new-qq-token"))
    path.endsWith("getTspSdkToken")->reply("200",JSONObject().put("sdk_token","qq-sdk").put("userId","qq-user"),"status")
    path=="/asd/v1/rt/data"->HTTPResponse(200,JSONObject().put("code","000000").put("body",JSONObject().put("vin",if(wrongVin) "LBBBBBBBBBBBBBBBB" else vin).put("doorLock",0).put("airState",1).put("electricitySurplus",62)).toString())
    path=="/asd/v1/vehicle/charge"->HTTPResponse(200,"""{"code":"000000","body":{"mainSwitch":1,"chargeAppointPlans":[]}}""")
    path.startsWith("/asc/")->{val b=JSONObject(body!!);writes.add(b);seq=b.getString("seq");if(lose) throw CheryException("transport");HTTPResponse(200,if(deny) """{"code":"A08980"}""" else """{"code":"A00079"}""")}
    path.endsWith("control/result")->HTTPResponse(200,"""{"code":"000000","body":{"content":{"vin":"$vin","data":{"seq":"$seq","result":"2"}}}}""")
    else->throw AssertionError("unexpected path $path")
   }
  }
 }
 private fun store()=Store().apply {values["qq.session"]=Session("00000000000",app=JSONObject().put("accessToken","qq-account"),sdk=JSONObject().put("sdk_token","qq-sdk").put("userId","qq-user")).toJson()}
 private fun service(s: Store,f: Fake)=QQVehicleService(s,Config.fromJson(javaClass.classLoader!!.getResourceAsStream("protocol_defaults.json")!!.bufferedReader().use {it.readText()}),f).apply {assertTrue(restore())}
 @Test fun discoveryUsesQQListAndPreservesRawMetadataWithoutSiriusFallback() {
  val s=store();val f=Fake();val v=service(s,f);val car=v.vehicles().single();assertEquals("qq",car.getString("platform"));assertEquals(99,car.getJSONObject("qqRecord").getInt("carType"));assertFalse(car.has("powerType"));assertEquals(vin,car.getString("vin"));assertEquals("qq-account",f.authHeaders[0]["Authorization2"]);assertFalse(f.paths.any {it.contains("car-manage")});assertEquals("chery-sentinel",s.read("session"));assertEquals("zhiyun-sentinel",s.read("zhiyun.session"))
 }
 @Test fun imagesAndSMSAreSeparateAndFailedLoginPreservesOldSession() {
  val s=store();val f=Fake();val v=service(s,f);val old=s.read("qq.session");assertEquals("fixture-image",v.imageChallenge("00000000000"));assertEquals(0,f.sms);v.sms("00000000000",JSONObject().put("imageCode","AB12"));assertEquals(1,f.sms);assertEquals(old,s.read("qq.session"));f.loginDeny=true;val e=assertThrows(QQLoginException::class.java) {v.login("00000000000","123456",true)};assertFalse(e.serverMessage.contains("00000000000"));assertFalse(e.serverMessage.contains("123456"));assertEquals(old,s.read("qq.session"));assertThrows(IllegalArgumentException::class.java) {v.login("00000000000","secret",false)}
 }
 @Test fun manualBindingIsReadValidatedAndAccountScoped() {
  val s=store();val f=Fake().apply {empty=true};val v=service(s,f);assertTrue(v.vehicles().isEmpty());v.bindAuthorizedVehicle(vin);assertTrue(v.vehicles().single().getBoolean("manualBinding"));assertEquals(0,f.writes.size)
  v.unbindLocalVehicle(vin);assertTrue(v.vehicles().isEmpty());v.bindAuthorizedVehicle(vin)
  val another=Session("00000000001",app=JSONObject().put("accessToken","other"),sdk=JSONObject().put("sdk_token","sdk").put("userId","user"));s.values["qq.session"]=another.toJson();assertTrue(v.restore());assertTrue(v.vehicles().isEmpty())
  f.wrongVin=true;assertThrows(CheryException::class.java) {v.bindAuthorizedVehicle(vin)};assertTrue(v.vehicles().isEmpty())
 }
 @Test fun writeAheadJournalBlocksReplayAfterLostResponseAndRestart() {
  val s=store();val f=Fake().apply {lose=true};val v=service(s,f);assertThrows(CheryException::class.java) {v.submit(Action.LOCK,vin,25,5)};assertNotNull(v.pending);assertTrue(s.read("qq.ticket")!!.contains("qq:"));val restarted=service(s,f);assertThrows(IllegalStateException::class.java) {restarted.submit(Action.UNLOCK,vin,25,5)};assertEquals(1,f.writes.size)
 }
 @Test fun storageAndUnsupportedControlsNeverSend() {
  val s=store();val f=Fake();val v=service(s,f)
  for(a in listOf(Action.START,Action.STOP,Action.FIND,Action.TAIL_OPEN)) assertThrows(IllegalStateException::class.java) {v.submit(a,vin,25,5)}
  assertThrows(IllegalArgumentException::class.java) {v.submit(Action.AIR_ON,vin,24,10)}
  s.rejectTicket=true;assertThrows(IllegalStateException::class.java) {v.submit(Action.LOCK,vin,25,5)};assertTrue(f.writes.isEmpty())
 }
 @Test fun scheduleHasOneDailyPlanAndExplicitDenialClearsOnlyItsOwnMarker() {
  val s=store();val f=Fake();val v=service(s,f);v.submitChargePlan(vin,QQChargePlan("23:55","09:00"));val b=f.writes.single();val plan=b.getJSONArray("chargeAppointPlans").getJSONObject(0);assertEquals(1435,plan.getInt("startTime"));assertEquals(545,plan.getInt("timeConsuming"));assertEquals(7,plan.getJSONArray("cycleData").length());assertNotNull(v.pending);v.receipt(false);assertNull(v.pending)
  f.deny=true;assertThrows(CheryException::class.java) {v.submit(Action.LOCK,vin,25,5)};assertNull(v.pending);assertNull(s.read("qq.ticket"));assertEquals("chery-sentinel",s.read("session"))
 }
 @Test fun changingQQAccountCannotQueryOldTicketOrResumeItsControl() {
  val s=store();val f=Fake();val v=service(s,f);v.submit(Action.LOCK,vin,25,5);val ticket=v.pending
  s.values["qq.session"]=Session("00000000001",app=JSONObject().put("accessToken","other"),sdk=JSONObject().put("sdk_token","sdk").put("userId","user")).toJson();v.restore();val calls=f.paths.size;assertThrows(IllegalStateException::class.java) {v.receipt(false)};assertEquals(calls,f.paths.size);assertEquals(ticket,v.pending)
 }
 @Test fun invalidPlansAreRejectedBeforeAnyWrite() {
  for(p in listOf(QQChargePlan("24:00","07:00"),QQChargePlan("23:00","23:00"),QQChargePlan("2:00","07:00"))) assertThrows(IllegalArgumentException::class.java) {p.validate()}
  assertTrue(ConfiguredControl.allows("toggle:AIR","qq"));assertFalse(ConfiguredControl.allows("toggle:ENGINE","qq"));assertFalse(ConfiguredControl.allows("air","qq"));assertEquals(setOf("state","charge","location"),VehicleData.keys("qq").toSet())
 }
 @Test fun qqShortcutAndWidgetConfigurationKeepProviderAndFixedParameters() {
  val e=HomeQuickAction(title="QQ空调",provider="qq",account="qq:"+"a".repeat(64),vin=vin,vehicleName="QQ3",action=Action.AIR_ON,temperature=25,minutes=5)
  e.validate();assertEquals(e,HomeQuickAction.parse(e.json()));assertThrows(IllegalArgumentException::class.java) {e.copy(temperature=24).validate()};assertThrows(IllegalArgumentException::class.java) {e.copy(action=Action.FIND).validate()}
  val w=WidgetRecord(10,"revision","token",vin,"QQ3","qq:"+"a".repeat(64),25,5,provider="qq")
  assertEquals("qq",WidgetRecord.parse(w.json()).provider)
  assertFalse(WidgetCustomization.available("engineStart","qq"));assertTrue(WidgetCustomization.available("toggleAir","qq"));assertFalse(WidgetCustomization.available("findCar","qq"))
 }
 @Test fun login401IsNotMisreportedAsSessionExpiryAndDoesNotErasePreviousSession() {
  val s=store();val f=Fake().apply {loginHttp401=true};val v=service(s,f);val before=s.read("qq.session")
  val e=assertThrows(IllegalStateException::class.java) {v.login("00000000000","123456",true)}
  assertTrue(e.message!!.contains("HTTP 401"));assertEquals(before,s.read("qq.session"));assertEquals(1,f.paths.count {it.endsWith("loginWithBody2")})
 }
}
