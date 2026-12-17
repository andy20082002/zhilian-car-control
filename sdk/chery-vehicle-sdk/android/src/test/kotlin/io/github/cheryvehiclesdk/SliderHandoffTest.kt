package io.github.cheryvehiclesdk
import org.junit.Test
import org.junit.Assert.*
import java.io.File
class SliderHandoffTest {
 private val phone="00000000000"
 private fun verified():SliderSession {val s=SliderSession(phone);s.acceptMessage("""{"method":"sliderCaptcha","data":{"platform":4,"ticket":"synthetic-ticket","randstr":"synthetic-rand"}}""",SliderSession.PAGE_URL);return s}
 @Test fun noReplayAfterTransportFailureForBothChannels() {
  for(channel in CheryLoginChannel.values()) {
   var calls=0;val c=CheryClient(Config.fromJson(File("src/main/assets/protocol_defaults.json").readText()),HTTPTransport {_,_,_,_,_->calls++;throw CheryException("transport")},loginChannel=channel);val s=verified()
   assertThrows(CheryException::class.java) {c.sendSmsCodeWithSlider(phone,s)};assertEquals("consumed",s.status);assertEquals(1,calls)
   assertThrows(IllegalArgumentException::class.java) {c.sendSmsCodeWithSlider(phone,s)};assertEquals(1,calls)
  }
 }
 @Test fun cancellationAndWrongPhoneCannotSend() {
  var calls=0;val c=CheryClient(Config.fromJson(File("src/main/assets/protocol_defaults.json").readText()),HTTPTransport {_,_,_,_,_->calls++;HTTPResponse(200,"{}")});val s=verified()
  assertThrows(IllegalArgumentException::class.java) {c.sendSmsCodeWithSlider("11111111111",s)};assertEquals("verified",s.status);s.cancel()
  assertThrows(IllegalArgumentException::class.java) {c.sendSmsCodeWithSlider(phone,s)};assertEquals(0,calls)
 }
}
