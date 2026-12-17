package io.github.cheryvehiclesdk
import org.json.JSONObject
import org.json.JSONArray
import org.junit.Test
import org.junit.Assert.*
class STSPCommonTest {
 fun normalized(v:Any?):Any? = when(v){is JSONObject -> v.keys().asSequence().associateWith { normalized(v.opt(it)) };is JSONArray -> (0 until v.length()).map { normalized(v.opt(it)) };else -> v}
 @Test fun profileUsesFuns(){val p=VehicleCapabilities.profile(JSONObject().put("platform",2),"chery",JSONObject("{\"funs\":[{\"cmdCode\":\"00717\"}]}"));assertTrue(p.getBoolean("electric_tailgate_control_listed"));assertTrue(p.isNull("electric_tailgate_open_authorized"))}
 @Test fun sharedContract(){
  val f=JSONObject(javaClass.getResource("/stsp_common_vectors.json")!!.readText())
  val controls=f.getJSONArray("controls");for(i in 0 until controls.length()){val c=controls.getJSONObject(i);val got=STSP.control(c.getString("action"),c.getJSONObject("params")).getJSONObject("command");assertEquals(normalized(c.getJSONObject("command")),normalized(got))}
  val invalid=f.getJSONArray("invalid");for(i in 0 until invalid.length()){val c=invalid.getJSONObject(i);try{STSP.control(c.getString("action"),c.getJSONObject("params"));fail("invalid accepted")}catch(e:Exception){}}
  val caps=f.getJSONArray("capabilities");for(i in 0 until caps.length()){val view=VehicleCapabilities.stspControls(caps.opt(i)).getJSONObject("controls");if(i==0){assertTrue(view.getJSONObject("lock").getBoolean("service_listed"));assertFalse(view.getJSONObject("air").getBoolean("service_listed"))}else{assertTrue(view.getJSONObject("lock").isNull("service_listed"))};assertTrue(view.getJSONObject("sunroof").isNull("service_listed"));for(k in view.keys()){val row=view.getJSONObject(k);assertTrue(row.isNull("hardware"));assertTrue(row.isNull("account_authorized"));assertTrue(row.isNull("executable"))}}
 }
}
