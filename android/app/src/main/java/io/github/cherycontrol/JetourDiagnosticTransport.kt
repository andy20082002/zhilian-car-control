package io.github.cherycontrol
import io.github.cheryvehiclesdk.*
import org.json.JSONObject
import java.net.URI
import java.util.concurrent.atomic.AtomicLong

/** Fixed metadata only, irrespective of the diagnostic redaction setting. Never records wire bodies. */
class JetourDiagnosticTransport(private val base:HTTPTransport=NativeHTTPTransport(),private val record:(String,JSONObject)->Unit={e,d->DiagnosticLog.current?.record(e,d)}):HTTPTransport {
 companion object {private val counter=AtomicLong()}
 override fun request(method:String,url:String,headers:Map<String,String>,body:String?,timeoutMillis:Int):HTTPResponse {
  val path=runCatching {URI(url).path}.getOrDefault("")
  val stage=when {
   path.endsWith("/common/secret")->"login_material"
   path.endsWith("/common/mobile/sms")->"sms"
   path.contains("mobile-code-login")->"sms_login"
   path.contains("/uaa/mobile/token")->"password_login"
   else->"vehicle_api"
  }
  val id=counter.incrementAndGet();val start=(System.nanoTime()/1_000_000)
  fun data()=JSONObject().put("request_id",id).put("stage",stage)
  record("jetour.http.started",data())
  try {
   val response=base.request(method,url,headers,body,timeoutMillis)
   val d=data().put("http_status",response.status).put("elapsed_ms",(System.nanoTime()/1_000_000)-start)
   val root=runCatching {JSONObject(response.body)}.getOrNull()
   for(k in listOf("status","code","errorCode")) {
    val value=root?.opt(k)
    if(value is Number || value is String && Regex("[A-Z_a-z0-9-]{1,32}").matches(value))d.put(k,value)
   }
   record("jetour.http.finished",d);return response
  } catch(e:Exception) {record("jetour.http.failed",data().put("elapsed_ms",(System.nanoTime()/1_000_000)-start).put("result_uncertain",true));throw e}
 }
}
