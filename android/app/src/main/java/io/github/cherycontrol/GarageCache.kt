package io.github.cherycontrol

import org.json.JSONArray
import org.json.JSONObject

/** A display snapshot, never a login or a source of control authorization. */
internal class GarageCache(private val store: CredentialStore) {
    data class Garage(val cars: List<JSONObject>, val selected: JSONObject, val snapshot: JSONObject)

    private fun key(provider: String) = "garage.v2.$provider"

    fun clear(provider: String) = store.write(key(provider), null)

    fun save(provider: String, account: String, cars: List<JSONObject>, vin: String, snapshot: JSONObject) {
        if (account.isBlank() || vin.isBlank() || cars.count { it.optString("vin") == vin } != 1) {
            clear(provider)
            return
        }
        store.write(key(provider), JSONObject()
            .put("account", account).put("vin", vin).put("cars", JSONArray(cars))
            .put("snapshot", snapshot).toString())
    }

    fun read(provider: String, account: String, preferredVin: String?, followed: JSONObject?): Garage? {
        if (account.isBlank()) return null
        val target = followed?.takeIf {
            it.optString("provider") == provider && it.optString("account") == account &&
                it.optString("vin").isNotBlank()
        }
        val preferred = preferredVin?.takeIf { it.isNotBlank() } ?: target?.optString("vin")
        val cached = runCatching {
            val data = store.read(key(provider))?.let(::JSONObject) ?: return@runCatching null
            if (data.getString("account") != account) return@runCatching null
            val saved = data.getString("vin")
            val vin = preferred ?: saved
            if (vin.isBlank()) return@runCatching null
            val array = data.getJSONArray("cars")
            val cars = List(array.length()) { array.getJSONObject(it) }
            val car = cars.singleOrNull { it.optString("vin") == vin } ?: return@runCatching null
            Garage(cars, car, if (vin == saved) data.getJSONObject("snapshot") else JSONObject())
        }.getOrNull()
        if (cached != null) return cached
        // Upgrades may only have an encrypted widget target. Never trust the old provider-only cache.
        val car = target?.optJSONObject("car")?.takeIf { it.optString("vin") == preferred } ?: return null
        if (target.optString("vin") != preferred) return null
        return Garage(listOf(car), car, JSONObject())
    }
}
