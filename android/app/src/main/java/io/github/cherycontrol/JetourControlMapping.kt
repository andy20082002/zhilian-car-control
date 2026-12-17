package io.github.cherycontrol
import org.json.JSONObject

/** Catalog names shared by Jetour NTSP and STSP; the SDK performs wire conversion. */
object JetourControlMapping {
 fun basic(action:Action,temperature:Int,minutes:Int=10):Pair<String,JSONObject> {
  require(temperature in 16..30 && minutes in 5..30)
  val p=JSONObject()
  val name=when(action) {
   Action.LOCK,Action.UNLOCK->{p.put("lockType",if(action==Action.LOCK)"0" else "1");"lock"}
   Action.START,Action.STOP->{p.put("controlType",if(action==Action.START)"1" else "0");"engine"}
   Action.CLOSE,Action.OPEN,Action.VENT->{p.put("controlType",when(action){Action.CLOSE->"0";Action.OPEN->"1";else->"2"});"window"}
   Action.TAIL_OPEN,Action.TAIL_CLOSE->{p.put("controlType",if(action==Action.TAIL_OPEN)"1" else "0");"tailgate"}
   Action.FIND->{p.put("controlType",3);"find_car"}
   Action.AIR_ON,Action.AIR_OFF->{p.put("airControlType",if(action==Action.AIR_ON)"1" else "0");if(action==Action.AIR_ON)p.put("temperature",temperature.toString());"air"}
  }
  if(action==Action.START)p.put("times",15)
  if(action==Action.AIR_ON)p.put("times",minutes.toString())
  return name to p
 }
}
