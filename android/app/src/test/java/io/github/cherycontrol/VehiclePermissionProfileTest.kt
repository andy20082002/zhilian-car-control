package io.github.cherycontrol

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class VehiclePermissionProfileTest {
    private fun car(platform: String) = JSONObject().put("platform",platform)

    @Test fun zhiyunNeedsPositivePermissionForTheSelectedVehicle() {
        val car=car("zhiyun").put("vin","target").put("sunroofType","1")
        val other=JSONObject("""{"vin":"other","authoriy":{"children":[{"id":2,"state":1,"children":[{"id":209,"state":1}]}]}}""")
        for(body in listOf(null,JSONObject(),other)) {
            val profile=VehiclePermissionProfile.from(car,body)
            assertFalse(profile.hasTailgate)
            assertFalse(profile.sunroof)
        }
    }

    @Test fun cheryDirectionAlsoAppliesToSavedParameters() {
        val profile=VehiclePermissionProfile.from(car("0"),JSONArray("""[{"id":"20702"},{"id":209}]"""))
        assertTrue(profile.sunroof)
        assertFalse(profile.allows("basic:TAIL_OPEN"))
        assertTrue(profile.allows("basic:TAIL_CLOSE"))
        assertFalse(profile.allows("tailgate",JSONObject().put("controlType","1")))
        assertTrue(profile.allows("tailgate",JSONObject().put("controlType","0")))
        assertTrue(VehiclePermissionProfile.from(car("0"),JSONArray()).hasTailgate)
    }

    @Test fun stspUsesFunctionListAndJetourNtspSkipsStspQueries() {
        val car=car("2").put("_provider","jetour").put("_jetourPlatform","2")
        val profile=VehiclePermissionProfile.from(car,JSONObject("""{"funs":[{"cmdCode":"00714"}]}"""))
        assertTrue(profile.sunroof)
        assertTrue(VehiclePresentation.stsp(car))
        assertTrue(profile.allows("stspFeature:rapid_cool"))
        assertFalse(profile.hasTailgate)
        assertTrue("scenes" in VehicleData.keys(car))
        assertFalse("scenes" in VehicleData.keys("0"))
        car.put("_jetourPlatform","0")
        assertEquals(listOf("state","location"),VehicleData.keys(car))
        assertFalse(VehiclePresentation.stsp(car))
        assertFalse(VehiclePermissionProfile.from(car).allows("stspFeature:rapid_cool"))
    }

    @Test fun hybridKeepsEngineCapabilityButHomePrefersClimate() {
        val hybrid=car("zhiyun").put("engineType","2")
        assertTrue(VehiclePresentation.prefersClimateHomeControl(hybrid))
        assertTrue(VehiclePresentation.allows(Action.START,hybrid))
        assertFalse(VehiclePresentation.prefersClimateHomeControl(car("0").put("powerType",3)))
        assertTrue(VehiclePresentation.prefersClimateHomeControl(car("qq")))
        assertFalse(VehiclePresentation.allows(Action.START,car("0").put("powerType",1)))
    }
}
