package io.github.cherycontrol
import io.github.cheryvehiclesdk.*
import org.json.JSONObject
import org.junit.Test
import org.junit.Assert.*
class JetourDiagnosticTransportTest {
 @Test fun neverExportsCredentialsEvenWithoutRedaction() {
  val events=mutableListOf<String>()
  val t=JetourDiagnosticTransport(HTTPTransport {_,_,_,_,_->HTTPResponse(200,"""{"status":"FAILED","errorCode":"508","message":"fixture-private-message","data":{"pcode":"fixture-private-code"}}""")}) {e,d->events.add(e+d.toString())}
  t.request("POST","https://example.invalid/token?encryptParam=fixture-private-query",mapOf("Authorization" to "fixture-private-header"),"fixture-private-body",1000)
  val log=events.joinToString();assertTrue(log.contains("508"));for(v in listOf("message","code","query","header","body"))assertFalse(log.contains("fixture-private-$v"));assertEquals(2,events.size)
 }
 @Test fun failurePreservesExceptionButNotExceptionText() {
  val events=mutableListOf<String>();val failure=IllegalStateException("fixture-sensitive-exception")
  val t=JetourDiagnosticTransport(HTTPTransport {_,_,_,_,_->throw failure}) {e,d->events.add(e+d.toString())}
  assertSame(failure,runCatching {t.request("POST","https://example.invalid/a",emptyMap(),null,1000)}.exceptionOrNull());assertFalse(events.joinToString().contains("fixture-sensitive"));assertTrue(events.last().contains("result_uncertain"))
 }
}
