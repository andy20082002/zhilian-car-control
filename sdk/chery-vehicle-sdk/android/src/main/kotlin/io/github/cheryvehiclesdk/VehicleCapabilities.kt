package io.github.cheryvehiclesdk

import org.json.JSONArray
import org.json.JSONObject

/** Permission evidence and equipment evidence are intentionally separate. No network or controls. */
object VehicleCapabilities {
    fun stspControls(permissions: Any? = null): JSONObject {
        val mapping=mapOf("rapid_cool" to null,"rapid_heat" to null,"air_clean" to null,"high_temperature_sterilize" to null,"green_cabin" to null,"pet_mode" to null,"sentinel_mode" to null,"defense_mode" to null,"camping_mode" to null,"vehicle_power" to null,"phev_power" to null,"air_purifier" to null,"charging_flap" to null,"charging_port_lock" to "00764","nap_mode" to null,"battery_preheat" to null,"charge_limit" to "00784","charge_schedule" to "00720","travel_schedule" to "00810","welcome_light" to null,"low_beam" to null,"vehicle_inspection" to null,"cab_overheat" to null,"remote_start" to "00779","power_doors" to null,"scene_control" to null,"front_defrosting" to "00657","lock" to "00623","engine" to "00779","air" to "1010","window" to "00715","tailgate" to "00717","find_car" to "00625","sunroof" to null,"charge_start_stop_control" to "00749","steering_wheel_control" to "00718","seat" to "00719")
        val rows=(permissions as? JSONObject)?.optJSONArray("funs")
        var valid=rows!=null && rows.length()>0;val ids=mutableSetOf<String>()
        if(rows!=null)for(i in 0 until rows.length()){val code=rows.optJSONObject(i)?.opt("cmdCode");if(code !is String || !Regex("[A-Za-z0-9]+").matches(code) || !ids.add(code)){valid=false;break}}
        val controls=JSONObject();for((action,code)in mapping){controls.put(action,JSONObject().put("sdk_supported",true).put("service_listed",if(valid&&code!=null)ids.contains(code) else JSONObject.NULL).put("account_authorized",JSONObject.NULL).put("hardware",JSONObject.NULL).put("executable",JSONObject.NULL).put("permission_code",code?:JSONObject.NULL))}
        return JSONObject().put("schema_version",1).put("platform","2").put("controls",controls)
    }
    internal fun code(value: Any?): String? = when(value) {
        is String -> value.trim().takeIf { Regex("[0-9]+").matches(it) }
        is Number -> value.toDouble().takeIf { it.isFinite() && it>=0 && it<=9007199254740991.0 && it%1.0==0.0 }?.let { value.toLong().toString() }
        else -> null
    }
    fun zhiyunPermission(body: JSONObject?, path: List<String>): Boolean? {
        if(path.isEmpty() || path.size>8 || path.any { it.isBlank() }) throw ZhiyunException("invalid_input")
        var children=body?.optJSONObject("authoriy")?.optJSONArray("children") ?: return null
        for((index,id) in path.map { it.trim() }.withIndex()) {
            val matches=(0 until children.length()).mapNotNull { children.optJSONObject(it) }.filter { code(it.opt("id"))==id }
            if(matches.size!=1) return null
            val node=matches[0]
            when(code(node.opt("state"))) { "0" -> return false; "1" -> {}; else -> return null }
            if(index==path.lastIndex) return true
            children=node.optJSONArray("children") ?: return null
        }
        return null
    }
    fun cheryPermissionListed(body: JSONArray?, id: String): Boolean? {
        if(code(id)==null || id.isEmpty()) throw ZhiyunException("invalid_input")
        if(body==null || body.length()==0) return null
        var matches=0;var valid=true
        for(i in 0 until body.length()) { val value=body.optJSONObject(i)?.let { code(it.opt("id")) };if(value==null) valid=false else if(value==code(id)) matches++ }
        return when { matches==1 -> true;matches>1 -> null;valid -> false;else -> null }
    }
    fun profile(vehicle: JSONObject, protocol: String, permissions: Any?=null): JSONObject {
        if(protocol!="chery" && protocol!="zhiyun0300") throw ZhiyunException("invalid_input")
        val zhiyun=protocol=="zhiyun0300";val field=if(zhiyun) "engineType" else "powerType";val rawCode=code(vehicle.opt(field))
        val types=if(zhiyun) mapOf("1" to "electric","2" to "hybrid","3" to "fuel") else mapOf("2" to "hybrid","3" to "fuel")
        val body=permissions as? JSONObject
        val stsp = !zhiyun && code(vehicle.opt("platform"))=="2"
        val listed=if(zhiyun) zhiyunPermission(body,listOf("2","207")) else if(stsp) stspControls(permissions).getJSONObject("controls").getJSONObject("tailgate").opt("service_listed") as? Boolean else {
            val a=cheryPermissionListed(permissions as? JSONArray,"207");val b=cheryPermissionListed(permissions as? JSONArray,"00717")
            if(a==true || b==true) true else if(a==false && b==false) false else null
        }
        val legacy=code(vehicle.opt("platform"))=="0" || cheryPermissionListed(permissions as? JSONArray,"207")==true
        fun cheryAction(id: String): Boolean? { if(stsp)return null;val p=cheryPermissionListed(permissions as? JSONArray,id);return if(p==true) true else if(p==false && legacy) false else null }
        fun nullable(v: Any?): Any=v ?: JSONObject.NULL
        return JSONObject().put("schema_version",1).put("protocol",protocol).put("powertrain",types[rawCode] ?: "unknown")
            .put("powertrain_field",field).put("powertrain_code",nullable(rawCode))
            .put("supports_remote_control",nullable(vehicle.opt("supportControl").takeIf {it is Boolean}))
            .put("trunk_unlock_authorized",nullable(if(zhiyun) zhiyunPermission(body,listOf("2","205","20502")) else cheryAction("20502")))
            .put("electric_tailgate_control_listed",nullable(listed))
            .put("electric_tailgate_open_authorized",nullable(if(zhiyun) zhiyunPermission(body,listOf("2","207","20701")) else cheryAction("20701")))
            .put("electric_tailgate_close_authorized",nullable(if(zhiyun) zhiyunPermission(body,listOf("2","207","20702")) else cheryAction("20702")))
            .put("electric_tailgate_hardware",JSONObject.NULL)
            .put("trip_view_authorized",nullable(if(zhiyun) null else cheryAction("105")))
            .put("trip_management_authorized",nullable(if(zhiyun) null else cheryAction("40301")))
            .put("trip_settings_authorized",nullable(if(zhiyun) null else cheryAction("40704")))
    }
}
