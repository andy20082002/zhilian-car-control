package io.github.cheryvehiclesdk
import org.junit.Test
import org.junit.Assert.*
import org.json.JSONObject
import java.io.File
import java.net.URI

class MiniProgramTest {
 private class Fake(vararg bodies: String): HTTPTransport {
  val replies=bodies.toMutableList();val calls=mutableListOf<Triple<String,Map<String,String>,String?>>()
  override fun request(method: String,url: String,headers: Map<String,String>,body: String?,timeoutMillis: Int): HTTPResponse {calls.add(Triple(url,headers,body));return HTTPResponse(200,replies.removeAt(0))}
 }
 private fun client(h: Fake)=CheryClient(Config.fromJson(File("src/main/assets/protocol_defaults.json").readText()),h,loginChannel=CheryLoginChannel.MINI_PROGRAM)
 @Test fun wireFormatAndLeadingZeroCode() {
  val h=Fake("""{"status":200,"data":true}""","""{"status":200,"data":{"accessToken":"synthetic-access","refreshToken":"synthetic-refresh","source":21}}""");val c=client(h)
  c.sendSmsCode("00000000000");c.loginSms("00000000000","001234")
  val sms=h.calls[0];assertEquals("client_id=bigapp",URI(sms.first).rawQuery);assertFalse(sms.second.containsKey("encryptFlag"));assertFalse(sms.second.containsKey("agent"));assertEquals("24083001",sms.second["appVersionCode"])
  val b=JSONObject(sms.third!!);assertEquals("ASYNC_VERIFICATION_CODE",b.getString("template"));assertEquals("4.0.0",b.getString("version"));assertFalse(b.has("slideVerifyParam"))
  val login=JSONObject(h.calls[1].third!!);assertEquals("001234",login.getString("verificationCode"));assertEquals(21,login.getInt("source"));assertFalse(login.getBoolean("isCreatePassword"));assertFalse(login.has("deviceId"));assertEquals("CHERY",login.getString("tenantId"))
  val session=c.exportSession();assertEquals("mini_program",session.authChannel);assertEquals(0,session.sdk.length())
  val app=CheryClient(Config.fromJson(File("src/main/assets/protocol_defaults.json").readText()),h);assertThrows(CheryException::class.java) {app.importSession(session)}
 }
 @Test fun failuresPreserveLoginButAuthenticatedFailureClearsWithoutReplay() {
  val h=Fake("""{"status":401}""","""{"status":601}""");val c=client(h);c.importSession(Session("00000000000",app=JSONObject().put("accessToken","previous").put("expireAt",1),authChannel="mini_program"))
  assertThrows(CheryException::class.java) {c.loginSms("00000000000","001234")};assertEquals("previous",c.exportSession().app.getString("accessToken"))
  assertThrows(CheryException::class.java) {c.vehicles()};assertEquals(0,c.exportSession().app.length());assertEquals(2,h.calls.size);assertEquals("mergeAuthFlag=1&access_token=previous",URI(h.calls[1].first).rawQuery)
 }
 @Test fun unsupportedPasswordAndMalformedLoginNeverReplaceSession() {
  val h=Fake("""{"status":200,"data":{"accessToken":"new","refreshToken":"refresh","source":20}}""");val c=client(h)
  assertThrows(CheryException::class.java) {c.login("00000000000","test")};assertThrows(IllegalArgumentException::class.java) {c.loginSms("00000000000","1234abc")};assertEquals(0,h.calls.size)
  assertThrows(CheryException::class.java) {c.loginSms("00000000000","1234")};assertEquals(0,c.exportSession().app.length());assertEquals(1,h.calls.size)
 }
}
