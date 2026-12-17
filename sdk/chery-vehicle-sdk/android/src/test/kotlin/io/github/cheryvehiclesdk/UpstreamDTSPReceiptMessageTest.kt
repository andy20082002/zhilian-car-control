package io.github.cheryvehiclesdk
import org.json.JSONObject
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
class UpstreamDTSPReceiptMessageTest {
 private val ticket=CommandTicket("LAAAAAAAAAAAAAAAA","original","lock",true,1)
 private fun body()=JSONObject().put("vin",ticket.vin).put("seq",ticket.seq).put("result",0).put("codeMsg","服务端原始说明")
 @Test fun messageIsPreservedForAllMatchedStatuses() {
  assertEquals("服务端原始说明",DTSP.receipt(body(),ticket).message)
  val intermediate=DTSP.receipt(body().put("asyncLater",1),ticket);assertEquals("intermediate",intermediate.status);assertEquals("服务端原始说明",intermediate.message)
  val failure=DTSP.receipt(body().put("result",1).put("codeList",JSONArray().put(JSONObject().put("code","99"))),ticket)
  assertEquals("failed",failure.status);assertEquals("服务端原始说明",failure.message);assertEquals("99",failure.reasons.getJSONObject(0).getString("code"))
 }
 @Test fun unknownTypesAndOtherVehicleOrSequenceCannotLeakMessages() {
  for(value in listOf<Any>(123,JSONObject.NULL,JSONObject(),JSONArray())) assertEquals("",DTSP.receipt(body().put("codeMsg",value),ticket).message)
  assertEquals("",DTSP.receipt(body().apply {remove("codeMsg")},ticket).message)
  assertEquals("",DTSP.receipt(body().put("vin","LVVTEST0000000002"),ticket).message)
  assertEquals("",DTSP.receipt(body().put("seq","other"),ticket).message)
 }
}
