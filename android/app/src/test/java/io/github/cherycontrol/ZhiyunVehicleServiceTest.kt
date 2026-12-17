package io.github.cherycontrol
import io.github.cheryvehiclesdk.*
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
class ZhiyunVehicleServiceTest {
 private val vin="LVTDEMA1234567890"
 private class Store: CredentialStore {
  val values=mutableMapOf("zhiyun.session" to ZhiyunSession("stable-device","fixture-token").toJson(),"zhiyun.phone" to "00000000000","session" to "chery-sentinel")
  var rejectMarker=false
  override fun read(name: String)=values[name]
  override fun write(name: String,value: String?) {if(rejectMarker && name=="zhiyun.ticket") error("disk failure");if(value==null) values.remove(name) else values[name]=value}
 }
 private inner class Fake: HTTPTransport {
  var permissionBody=JSONObject()
  var submitted=JSONObject()
  var controls=0;var lose=false;var expired=false;var wrongSeq=false;var result="0";var deviceRequired=false
  var door="0";var engine="0";var air="0";var applyCommands=false;var sunroofType: Int?=null
  val calls=mutableListOf<String>();val codes=mutableListOf<String>()
  override fun request(method: String,url: String,headers: Map<String,String>,body: String?,timeoutMillis: Int): HTTPResponse {
   assertTrue(timeoutMillis<=12000);val j=JSONObject(body!!);val type=j.getString("serviceType");calls.add(type)
   if(expired) return HTTPResponse(200,"""{"resultCode":"0406"}""")
   fun reply(data: JSONObject)=HTTPResponse(200,JSONObject().put("resultCode","0200").put("data",data).toString())
   return when(type) {
    "900"->reply(JSONObject().put("vehicleList",org.json.JSONArray().put(JSONObject().put("vin",vin).put("typeDesc","测试车型").put("engineType","2").put("airType",1).put("sunroofType",sunroofType))))
    "911"->reply(JSONObject().put("vin",vin).put("seq",if(wrongSeq) "other" else "original").put("result",result).put("doorLock",door).put("engineState",engine).put("airState",air).put("mileageSurplus",400).put("electricitySurplus",75).put("electricitymileage",80).put("time","vehicle-time").put("systemDatetime","server-time"))
    "970"->{controls++;submitted=j.getJSONObject("data")
     if(applyCommands) {
      val d=j.getJSONObject("data");val p=d.getJSONObject("paras")
      when(d.getString("instruction")) {"1104"->door=p.optString("0002");"1103"->engine=p.optString("0002");"1105"->air=p.optString("0002")}
     }
     if(lose) throw java.io.IOException("synthetic drop");reply(JSONObject().put("result",1).put("seq","original"))}
    "921"->{codes.add(j.getJSONObject("data").getString("validateCode"));reply(JSONObject())}
    "105"->if(deviceRequired) HTTPResponse(200,"""{"resultCode":"0843"}""") else HTTPResponse(200,"""{"resultCode":"0200","globalId":"fresh-token"}""")
    "972"->reply(permissionBody)
    "920","107","108"->reply(JSONObject())
    else->throw AssertionError(type)
   }
  }
 }
 @Test fun readsProviderSpecificStateAndEnergyWithoutChangingCherySession() {val s=Store();val f=Fake();val v=ZhiyunVehicleService(s,f);assertEquals("测试车型",v.vehicles().single().getString("vehicleName"));val state=v.state(vin);assertEquals("vehicle-time",state.getString("time"));assertEquals("1",state.getString("airState"));assertEquals(75,state.getInt("electricitySurplus"));assertEquals("chery-sentinel",s.read("session"))}
 @Test fun markerWriteFailurePreventsControl() {val s=Store();val f=Fake();val v=ZhiyunVehicleService(s,f);s.rejectMarker=true;assertThrows(IllegalStateException::class.java) {v.submit(Action.LOCK,vin,24,10)};assertEquals(0,f.controls)}
 @Test fun lostResponseRetainsMarkerAndBlocksRepeatAcrossRestart() {val s=Store();val f=Fake();f.lose=true;val v=ZhiyunVehicleService(s,f);assertThrows(ZhiyunException::class.java) {v.submit(Action.LOCK,vin,24,10)};assertNotNull(v.pending);assertEquals("",v.pending!!.seq);val restored=ZhiyunVehicleService(s,f);assertThrows(IllegalStateException::class.java) {restored.submit(Action.LOCK,vin,24,10)};assertEquals(1,f.controls)}
 @Test fun receiptsMustMatchAndSurviveRestart() {val s=Store();val f=Fake();val v=ZhiyunVehicleService(s,f);v.submit(Action.START,vin,24,10);val r=ZhiyunVehicleService(s,f);f.wrongSeq=true;assertEquals("pending",r.receipt(false).status);assertNotNull(r.pending);f.wrongSeq=false;assertEquals("success",r.receipt(false).status);assertNull(r.pending)}
 @Test fun expirationAndLogoutKeepStableIdentityAndPendingTicket() {val s=Store();val f=Fake();val v=ZhiyunVehicleService(s,f);v.submit(Action.LOCK,vin,24,10);f.expired=true;assertThrows(SessionExpiredException::class.java) {v.vehicles()};assertFalse(v.restore());val saved=ZhiyunSession.fromJson(s.read("zhiyun.session")!!);assertEquals("stable-device",saved.deviceId);assertEquals("",saved.globalId);assertNotNull(v.pending);v.logout();assertNotNull(v.pending);assertEquals("chery-sentinel",s.read("session"))}
 @Test fun deviceVerificationDoesNotReuseLoginCodeOrLoginAutomatically() {val s=Store();val f=Fake();val v=ZhiyunVehicleService(s,f);f.deviceRequired=true;val e=assertThrows(ZhiyunException::class.java) {v.login("00000000000","012345",true)};assertEquals("0843",e.code);v.sendDeviceCode("00000000000");v.verifyDevice("00000000000","654321");assertFalse(v.restore());f.deviceRequired=false;v.login("00000000000","112233",true);assertTrue(v.restore());assertEquals(listOf("012345","112233"),f.codes);assertTrue(f.calls.containsAll(listOf("107","108")))}
 @Test fun conservativeCommandCapabilities() {val car=JSONObject().put("airType",1);for(action in listOf(Action.TAIL_OPEN,Action.TAIL_CLOSE)) assertThrows(IllegalStateException::class.java) {ZhiyunVehicleService.command(action,car,24,10)};assertThrows(IllegalArgumentException::class.java) {ZhiyunVehicleService.command(Action.AIR_ON,car,24,20)};assertThrows(IllegalStateException::class.java) {ZhiyunVehicleService.command(Action.AIR_ON,JSONObject(),24,10)};assertEquals(15,ZhiyunVehicleService.command(Action.START,car,24,10).minutes)}
 @Test fun zhiyunSecretsAreRedacted() {val raw=JSONObject().put("globalId","secret").put("validateCode","123456").put("telephone","00000000000").put("loginName","account");val clean=DiagnosticRedactor.clean(raw).toString();assertFalse(clean.contains("secret"));assertFalse(clean.contains("123456"));assertFalse(clean.contains("00000000000"));assertFalse(clean.contains("account"))}
 @Test fun airOffDoesNotValidateUnusedDuration() {assertEquals("air_off",ZhiyunVehicleService.command(Action.AIR_OFF,JSONObject().put("airType",1),24,30).action)}
 @Test fun uncertainSpecialReceiptRetainsTicketAndExplainsWhy() {val s=Store();val f=Fake();val v=ZhiyunVehicleService(s,f);v.submit(Action.START,vin,24,10);f.result="5";val r=v.receipt(false);assertEquals("pending",r.status);assertNotNull(v.pending);assertTrue(VehicleService.resultMessage(r).contains("需核实"));assertEquals(1,f.controls)}
 @Test fun blankSequenceCannotCauseAnyReceiptNetworkRequest() {val s=Store();val f=Fake();f.lose=true;val v=ZhiyunVehicleService(s,f);assertThrows(ZhiyunException::class.java) {v.submit(Action.LOCK,vin,24,10)};val count=f.calls.size;assertThrows(PendingReceiptUnavailable::class.java) {v.receipt(false)};assertEquals(count,f.calls.size)}
 @Test fun zhiyunCommandAndReceiptSynchronizePeersThroughActualAdapter() {
  val store=Store();val fake=Fake().apply {door="1";applyCommands=true};val service=ZhiyunVehicleService(store,fake)
  val account=service.accountTag()
  val source=WidgetRecord(1,"r1","t1",vin,"智云车辆",account,provider="zhiyun")
  val peer=source.copy(id=2,revision="r2",token="t2",temperature=28,minutes=15,running=true)
  val foreign=source.copy(id=3,provider="chery",token="foreign")
  val records=mutableMapOf(1 to source,2 to peer,3 to foreign)
  val journal=object: WidgetJournal {
   override fun read(id: Int)=records[id]
   override fun replace(expected: WidgetRecord,replacement: WidgetRecord): Boolean {val current=records[expected.id] ?: return false;if(current.revision!=expected.revision || current.token!=expected.token)return false;records[expected.id]=replacement;return true}
   override fun publishSnapshot(source: WidgetRecord) {records.values.toList().forEach {WidgetStateSync.sibling(it,source)?.let {updated->records[it.id]=updated}}}
  }
  val backend=object: WidgetBackend {
   override fun restore()=service.restore()
   override fun account()=service.accountTag()
   override fun vehicles()=service.vehicles()
   override fun state(vin: String)=service.state(vin)
   override fun pending()=service.pending
   override fun submit(action: Action,vin: String,temperature: Int,minutes: Int) {service.submit(action,vin,temperature,minutes)}
   override fun receipt(wait: Boolean)=service.receipt(wait)
  }
  val e=WidgetEngine(journal,backend);e.run(1,"r1","t1","SET_LOCK",false)
  assertEquals(1,fake.controls);assertNull(service.pending)
  assertEquals(Action.UNLOCK,WidgetToggle.next("LOCK",records.getValue(1).snapshot))
  assertEquals(Action.UNLOCK,WidgetToggle.next("LOCK",records.getValue(2).snapshot))
  assertFalse(records.getValue(2).running);assertEquals(28,records.getValue(2).temperature);assertEquals(15,records.getValue(2).minutes)
  assertEquals(foreign,records.getValue(3))
  e.run(2,"r2","t2","SET_LOCK",false);assertEquals(1,fake.controls)
 }

 @Test fun hostActionsMatchZhiyunWireContract() {
  val expected=mapOf(Action.LOCK to Pair("1104","0002:0"),Action.UNLOCK to Pair("1104","0002:1"),Action.FIND to Pair("1101",""),Action.START to Pair("1103","0002:1,300D:15"),Action.STOP to Pair("1103","0002:0"),Action.CLOSE to Pair("1107","3011:0"),Action.VENT to Pair("1107","3011:1"),Action.OPEN to Pair("1107","3011:3"),Action.AIR_ON to Pair("1105","0002:1,3010:1,3001:240,300D:10"),Action.AIR_OFF to Pair("1105","0002:0,3010:1,3001:0"))
  for((action,wire) in expected) {val (instruction,body)=ZhiyunVehicleService.command(action,JSONObject().put("airType",1),24,10).wire();assertEquals(action.name,wire.first,instruction);val params=wire.second.split(',').filter {it.isNotEmpty()};assertEquals(params.size,body.length());for(p in params) {val (key,value)=p.split(':');assertEquals(action.name,value.toInt(),body.getInt(key))}}
 }

 @Test fun configuredSunroofRejectsUnknownTypeWithoutSending() {
  val store=Store();val fake=Fake();val v=ZhiyunVehicleService(store,fake)
  assertThrows(IllegalStateException::class.java) {v.submitConfigured(ConfiguredControl(title="天窗",action="zhiyun:sunroofOpen"),vin)}
  assertEquals(0,fake.controls);assertNull(v.pending)
 }
 @Test fun configuredSunroofLostResponseBlocksResendAfterRestart() {
  val store=Store();val fake=Fake().apply {sunroofType=1;permissionBody=grants();lose=true};val v=ZhiyunVehicleService(store,fake)
  val c=ConfiguredControl(title="天窗",action="zhiyun:sunroofOpen")
  assertThrows(ZhiyunException::class.java) {v.submitConfigured(c,vin)}
  assertEquals("zhiyun:sunroofOpen",v.pending!!.action)
  assertThrows(IllegalStateException::class.java) {ZhiyunVehicleService(store,fake).submitConfigured(c,vin)}
  assertEquals(1,fake.controls)
 }
 @Test fun trunkRequiresPositivePermissionBeforeMarkerOrControl() {
  val store=Store();val fake=Fake();val v=ZhiyunVehicleService(store,fake)
  assertThrows(IllegalStateException::class.java) {v.submitConfigured(ConfiguredControl(title="后备箱",action="zhiyun:trunkUnlock"),vin)}
  assertTrue("972" in fake.calls);assertEquals(0,fake.controls);assertNull(v.pending)
 }

 private fun grants(open:Int=0,close:Int=0,unlock:Int=0,roof:Int=1)=JSONObject("""
  {"authoriy":{"children":[{"id":"2","state":"1","children":[
    {"id":205,"state":1,"children":[{"id":20502,"state":$unlock}]},
    {"id":207,"state":1,"children":[{"id":20701,"state":$open},{"id":20702,"state":$close}]},
    {"id":209,"state":$roof}
  ]}]}}
 """)
 @Test fun unlockNeverGrantsPoweredMovement() {
  val fake=Fake().apply {permissionBody=grants(unlock=1)}
  val service=ZhiyunVehicleService(Store(),fake)
  val profile=VehiclePermissionProfile.from(service.vehicles().single(),fake.permissionBody)
  assertTrue(profile.trunkUnlock)
  assertEquals("后备箱解锁",profile.tailgateTitle)
  for(action in listOf("electricTailgateOpen","electricTailgateClose")) {
   assertThrows(IllegalStateException::class.java) {service.submitConfigured(ConfiguredControl(title="尾门",action="zhiyun:$action"),vin)}
  }
  assertEquals(0,fake.controls)
  assertNull(service.pending)
  service.submitConfigured(ConfiguredControl(title="后备箱解锁",action="zhiyun:trunkUnlock"),vin)
  assertEquals("1106",fake.submitted.getString("instruction"))
 }
 @Test fun tailgateDirectionsAreIndependentAndReceiptsSurviveRestart() {
  for(open in listOf(0,1)) {
   val store=Store()
   val fake=Fake().apply {permissionBody=grants(open,1-open)}
   val service=ZhiyunVehicleService(store,fake)
   val a=ConfiguredControl(title="开",action="zhiyun:electricTailgateOpen")
   val b=ConfiguredControl(title="关",action="zhiyun:electricTailgateClose")
   assertThrows(IllegalStateException::class.java) {service.submitConfigured(if(open==1)b else a,vin)}
   assertNull(service.pending)
   service.submitConfigured(if(open==1)a else b,vin)
   assertEquals(1,fake.controls)
   assertEquals("1108",fake.submitted.getString("instruction"))
   assertEquals(open,fake.submitted.getJSONObject("paras").getInt("3023"))
   val restored=ZhiyunVehicleService(store,fake)
   assertEquals("success",restored.receipt(false).status)
   assertNull(restored.pending)
  }
 }
 @Test fun sunroofPermissionRecheckedAndDirectionsMatch() {
  for((direction,expected) in mapOf("Open" to 1,"Vent" to 2,"Close" to 0)) {
   val fake=Fake().apply {sunroofType=0;permissionBody=grants()}
   val service=ZhiyunVehicleService(Store(),fake)
   val control=ConfiguredControl(title="天窗",action="zhiyun:sunroof$direction")
   val car=service.vehicles().single()
   assertTrue(VehiclePermissionProfile.from(car,fake.permissionBody).allows(control))
   fake.permissionBody=grants(roof=0)
   assertThrows(IllegalStateException::class.java) {service.submitConfigured(control,vin)}
   assertEquals(0,fake.controls)
   assertNull(service.pending)
   fake.permissionBody=grants()
   service.submitConfigured(control,vin)
   assertEquals("1109",fake.submitted.getString("instruction"))
   assertEquals(expected,fake.submitted.getJSONObject("paras").getInt("3017"))
   assertEquals(0,fake.submitted.getJSONObject("paras").getInt("3026"))
  }
 }
}
