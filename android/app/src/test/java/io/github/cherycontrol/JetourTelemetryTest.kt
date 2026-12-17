package io.github.cherycontrol
import org.json.JSONObject
import org.junit.Test
import org.junit.Assert.*
class JetourTelemetryTest {
 @Test fun mapsJetourFieldsWithoutChangingRawInput() {val raw=JSONObject().put("fuelLevel",90).put("drivMileage",574).put("mileage",10882).put("avgFuelConsumption",12.1);val s=JetourTelemetry.normalize(raw);assertEquals(90,s.getInt("oilSurplus"));assertEquals(574,s.getInt("mileageSurplus"));assertEquals(10882,s.getInt("odometer"));assertEquals(12.1,s.getDouble("averageFuel"),0.0);assertFalse(raw.has("oilSurplus"))}
 @Test fun preservesNumericAndStringZero() {val s=JetourTelemetry.normalize(JSONObject().put("oilSurplus",0).put("fuelLevel",90).put("drivMileage","0"));assertEquals(0,s.getInt("oilSurplus"));assertEquals("0",s.getString("mileageSurplus"))}
 @Test fun fillsNullAndBlankCanonicalValues() {val s=JetourTelemetry.normalize(JSONObject().put("oilSurplus",JSONObject.NULL).put("fuelLevel",25).put("odometer"," ").put("mileage",80));assertEquals(25,s.getInt("oilSurplus"));assertEquals(80,s.getInt("odometer"))}
 @Test fun invalidReadingsRemainUnknown() {val s=JetourTelemetry.normalize(JSONObject().put("fuelLevel",101).put("drivMileage",65535).put("mileage",-1).put("avgFuelConsumption","unavailable"));for(k in listOf("oilSurplus","mileageSurplus","odometer","averageFuel"))assertFalse(s.has(k))}
 @Test fun rejectsBooleanAndKeepsInvalidCanonicalUnknown() {val s=JetourTelemetry.normalize(JSONObject().put("oilSurplus",65535).put("fuelLevel",90).put("mileage",true));assertFalse(s.has("oilSurplus"));assertFalse(s.has("odometer"))}
 @Test fun rpmDeterminesEngineWithoutGuessingFromPowerState() {for((rpm,state) in listOf(0 to "0",900 to "1",10000 to "1"))assertEquals(state,JetourTelemetry.normalize(JSONObject().put("engineSpeedNow",rpm)).getString("engineState"));for(rpm in listOf<Any>(-1,10001,true,"NaN",JSONObject.NULL))assertFalse(JetourTelemetry.normalize(JSONObject().put("engineSpeedNow",rpm).put("engineState","1")).has("engineState"))}
}
