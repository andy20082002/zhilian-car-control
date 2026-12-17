package io.github.cherycontrol
import org.json.JSONObject

/** Jetour-only aliases; canonical zero is valid and must never fall back. */
object JetourTelemetry {
 fun normalize(raw:JSONObject):JSONObject {
  val out=JSONObject(raw.toString())
  for((source,target) in listOf("fuelLevel" to "oilSurplus","drivMileage" to "mileageSurplus","mileage" to "odometer","avgFuelConsumption" to "averageFuel")) {
   val existing=out.opt(target)
   if(existing==null || existing==JSONObject.NULL || existing is String && existing.isBlank()) {
    val value=raw.opt(source)
    if(value!=null && value!=JSONObject.NULL)out.put(target,value)
   }
  }
  for(k in listOf("oilSurplus","mileageSurplus","odometer","averageFuel")) {
   val value=out.opt(k)
   val n=if(value is Boolean) null else value?.toString()?.trim()?.toDoubleOrNull()
   if(n==null || !n.isFinite() || n<0 || n==65535.0 || k=="oilSurplus" && n>100)out.remove(k)
  }
  out.remove("engineState")
  val rpmValue=raw.opt("engineSpeedNow")
  val rpm=if(rpmValue is Boolean) null else rpmValue?.toString()?.trim()?.toDoubleOrNull()
  if(rpm!=null && rpm.isFinite() && rpm in 0.0..10000.0)out.put("engineState",if(rpm>0)"1" else "0")
  return out
 }
}
