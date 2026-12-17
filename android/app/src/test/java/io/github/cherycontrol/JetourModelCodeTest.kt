package io.github.cherycontrol
import org.json.JSONObject
import org.junit.Test
import org.junit.Assert.*
class JetourModelCodeTest {
 private val vin="LVVTEST0000000001"
 @Test fun validListCodeAvoidsPermissionsQuery() {assertEquals("F26",JetourModelCode.resolve(vin,JSONObject().put("vin",vin).put("modelCode"," F26 ")) {error("Must not query")})}
 @Test fun missingOrInvalidCodeQueriesPermissionsOnce() {for(value in listOf<Any>("", "unknown", "0", "65535", "0xffff", "null", 12, true, JSONObject.NULL)) {var calls=0;val code=JetourModelCode.resolve(vin,JSONObject().put("vin",vin).put("modelCode",value)) {calls++;JSONObject().put("vin",vin).put("modelCode","F26")};assertEquals("F26",code);assertEquals(1,calls)}}
 @Test fun invalidValuesRemainRejected() {for(v in listOf<Any>("a b","a/b","x".repeat(41),"\n",true,42,JSONObject.NULL))assertNull(JetourModelCode.parse(JSONObject().put("modelCode",v)))}
 @Test fun bothSourcesMissingStops() {assertTrue(runCatching {JetourModelCode.resolve(vin,JSONObject().put("vin",vin)) {JSONObject()}}.isFailure)}
 @Test fun wrongVehicleStops() {assertTrue(runCatching {JetourModelCode.resolve(vin,JSONObject().put("vin","OTHER").put("modelCode","F26")) {error("No query")}}.isFailure);assertTrue(runCatching {JetourModelCode.resolve(vin,JSONObject().put("vin",vin)) {JSONObject().put("vin","OTHER").put("modelCode","F26")}}.isFailure)}
 @Test fun permissionsFailureIsNotHiddenOrRetried() {var calls=0;assertTrue(runCatching {JetourModelCode.resolve(vin,JSONObject().put("vin",vin)) {calls++;error("query failed")}}.isFailure);assertEquals(1,calls)}
}
