package io.github.cheryvehiclesdk
import org.json.JSONObject
import java.net.URI
import java.util.UUID
class SliderSession(private val phone:String,private val clock:()->Double={System.nanoTime()/1e9}) {
 companion object {const val PAGE_URL="https://hybrid-sapp.chery.cn/pages/switch/indexTX";const val APPKEY="FFFF0000000001824788";const val SCENE="nc_register_h5"}
 private var lightSource:String?=null;private var lightNonce:String?=null
 private val lightweightHTML="<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1,viewport-fit=cover\"><title>滑块验证</title><style>body{font:16px system-ui;color:#263447;background:white;margin:24px;line-height:1.6}#status{white-space:pre-wrap}button{font:inherit;padding:10px 18px;border-radius:8px;border:1px solid #aab8c8;background:white}</style></head><body><p id=\"status\" role=\"status\">正在加载验证组件…</p><button id=\"cancel\">取消验证</button><script>\n(function(){'use strict';\nvar nonce=window.__CHERY_SLIDER_NONCE__||'__SDK_SLIDER_NONCE__';\nvar status=document.getElementById('status'),captcha=null,done=false;\nfunction emit(method,data){if(done)return;done=true;clearTimeout(timer);var bridge=window.spBridge;if(!bridge||typeof bridge.postMessage!=='function'){status.textContent='验证通道不可用，请关闭后重试';return;}bridge.postMessage(JSON.stringify({method:method,data:data||{},bridge_nonce:nonce}));}\nfunction fail(reason){status.textContent='验证组件加载或校验失败，请关闭后重试';emit('sliderError',{reason:reason});}\nvar timer=setTimeout(function(){fail('load_timeout');},20000);\nif(!nonce||nonce==='__SDK_SLIDER_NONCE__'){clearTimeout(timer);status.textContent='验证页面未初始化，请关闭后重试';return;}\nfunction callback(res){if(done)return;if(res.ret===2){emit('dismiss');return;}if(res.ret===0&&(res.errorCode===undefined||res.errorCode===0)&&typeof res.ticket==='string'&&res.ticket.length>0&&!/^(?:t|tr)error_/.test(res.ticket)&&typeof res.randstr==='string'&&res.randstr.length>0){emit('sliderCaptcha',{platform:4,ticket:res.ticket,randstr:res.randstr});}else{fail('verification_failed');}}\nvar script=document.createElement('script');script.src='https://turing.captcha.qcloud.com/TJCaptcha.js';script.async=true;\nscript.onerror=function(){fail('script_load_failed');};script.onload=function(){if(done)return;clearTimeout(timer);try{captcha=new TencentCaptcha('191544327',callback,{needFeedBack:false});status.textContent='请拖动滑块完成验证';captcha.show();}catch(error){fail('initialization_failed');}};\ndocument.getElementById('cancel').onclick=function(){emit('dismiss');if(captcha)captcha.destroy();};\nwindow.addEventListener('pagehide',function(){done=true;clearTimeout(timer);if(captcha)captcha.destroy();});\ndocument.head.appendChild(script);\n})();\n</script></body></html>\n"
 private val id=UUID.randomUUID().toString();private val deadline=clock()+300;private var current="pending";private var proof:JSONObject?=null
 init{require(Regex("[0-9]{11}").matches(phone))}
 val status:String get()=synchronized(this){if(current in listOf("pending","verified")&&clock()>=deadline){current="expired";proof=null};current}
 override fun toString()="SliderSession(status=$status)"
 @Synchronized fun descriptor():JSONObject=JSONObject().put("id",id).put("url",PAGE_URL+"?appkey="+APPKEY+"&scene="+SCENE).put("bridge_name","spBridge").put("status",status)
 @Synchronized fun cancel(){if(status in listOf("pending","verified")){current="cancelled";proof=null}}
 @Synchronized fun prepareLightweight(sourceURL:String):JSONObject{
  require(status=="pending"&&lightSource==null);val u=URI(sourceURL)
  val native=listOf("chery-captcha://local/slider.html","https://appassets.androidplatform.net/assets/chery_slider.html","resource://rawfile/chery_slider.html")
  val loop=Regex("http://127\\.0\\.0\\.1:[1-9][0-9]{0,4}/chery_slider\\.html").matches(sourceURL)&&u.port in 1..65535
  require(sourceURL in native||loop);val nonce=UUID.randomUUID().toString()+UUID.randomUUID().toString();lightSource=sourceURL;lightNonce=nonce
  val script="if(window.top===window&&location.href==="+JSONObject.quote(sourceURL)+"){window.__CHERY_SLIDER_NONCE__="+JSONObject.quote(nonce)+";}"
  return JSONObject().put("html",lightweightHTML.replaceFirst("__SDK_SLIDER_NONCE__",nonce)).put("source_url",sourceURL).put("bootstrap_script",script)
 }
 @Synchronized fun acceptMessage(message:String,sourceURL:String):String{
  require(status=="pending") {"Slider session not pending"}
  val u=URI(sourceURL)
  require(if(lightSource!=null)sourceURL==lightSource else (u.scheme=="https"&&u.host?.lowercase(java.util.Locale.ROOT)=="hybrid-sapp.chery.cn"&&u.port in listOf(-1,443)&&u.userInfo==null&&u.path=="/pages/switch/indexTX")) {"Slider source mismatch"}
  require(message.toByteArray(Charsets.UTF_8).size<=32768) {"Slider message too large"}
  val root=JSONObject(message);if(lightSource!=null){require(root.opt("bridge_nonce")==lightNonce);if(root.opt("method")=="sliderError"){cancel();error("Verification component failed")}};if(root.opt("method")=="dismiss"){cancel();return "cancelled"};if(root.opt("method")!="sliderCaptcha")return "ignored"
  val p=root.getJSONObject("data");val platform=p.opt("platform");require(platform is Number && platform.toDouble()==4.0)
  for((k,limit)in mapOf("ticket" to 16384,"randstr" to 1024)){val v=p.opt(k);require(v is String&&v.isNotEmpty()&&v.toByteArray(Charsets.UTF_8).size<=limit&&!v.any{it.code<33||it.code==127})}
  require(!p.getString("ticket").startsWith("terror_")&&!p.getString("ticket").startsWith("trerror_"));for(k in listOf("ret","errorCode"))if(p.has(k)){val v=p.get(k);require(v is Number&&v.toDouble()==0.0)}
  for((k,v)in mapOf("appkey" to APPKEY,"scene" to SCENE)){require(!p.has(k)||p.opt(k)==v);p.put(k,v)};require(p.toString().toByteArray(Charsets.UTF_8).size<=32768)
  proof=JSONObject(p.toString());current="verified";return "verified"
 }
 @Synchronized fun consume(phone:String):JSONObject{require(phone==this.phone&&status=="verified"&&proof!=null);val p=proof!!;proof=null;current="consumed";return JSONObject(p.toString())}
}
