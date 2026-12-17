package io.github.cherycontrol
import org.json.JSONObject
import java.util.Locale

object JetourModelCode {
 fun parse(value:JSONObject):String? {
  val raw=value.opt("modelCode") as? String ?: return null
  val code=raw.trim()
  return code.takeIf {it.lowercase(Locale.ROOT) !in setOf("0","65535","0xffff","unknown","null") && Regex("[A-Za-z0-9][A-Za-z0-9._-]{0,39}").matches(it)}
 }
 /** Query permissions only when this authorized vehicle's list row has no usable code. */
 fun resolve(vin:String,row:JSONObject,permissions:()->JSONObject):String {
  check(row.optString("vin")==vin) {"车辆记录不匹配，未发送指令"}
  parse(row)?.let {return it}
  val result=permissions()
  check(!result.has("vin") || result.isNull("vin") || result.opt("vin")==vin) {"权限返回车辆不匹配，未发送指令"}
  return parse(result) ?: error("车辆列表和权限接口均未返回有效车型代码，无法确认控制参数，未发送指令")
 }
}
