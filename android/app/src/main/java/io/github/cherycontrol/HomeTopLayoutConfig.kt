package io.github.cherycontrol

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class TelemetrySlotConfig(
    val title: String,
    val unit: String,
    val fieldKey: String,
    val showProgress: Boolean = false
) {
    val isRawField get() = fieldKey.startsWith("raw:")
    val rawFieldName get() = if (isRawField) fieldKey.removePrefix("raw:") else ""
}

data class StageBadgeConfig(
    val id: String,
    val enabled: Boolean = true,
    val title: String = "",
    val unit: String = "",
    val fieldKey: String
) {
    val positionName get() = when (id) {
        "frontLeft" -> "左前角标"
        "frontRight" -> "右前角标"
        "backLeft" -> "左后角标"
        "backRight" -> "右后角标"
        else -> id
    }
    val isDefaultTyre get() = fieldKey == "tyre:$id"
}

data class ResolvedStageBadge(
    val valueText: String,
    val unitText: String,
    val subtitleText: String,
    val dotColor: Int,
    val isWarning: Boolean
)

data class HomeTopLayoutConfig(
    val carFirst: Boolean = false,
    val slots: List<TelemetrySlotConfig> = defaultSlots,
    val stageBadges: List<StageBadgeConfig> = defaultStageBadges
) {
    companion object {
        val defaultSlots = listOf(
            TelemetrySlotConfig("", "%", "auto_energy", true),
            TelemetrySlotConfig("", "km", "auto_range", false),
            TelemetrySlotConfig("里程", "km", "odometer", false),
            TelemetrySlotConfig("车辆状态", "", "lock", false)
        )
        val defaultStageBadges = listOf(
            StageBadgeConfig("frontLeft", true, "", "", "tyre:frontLeft"),
            StageBadgeConfig("frontRight", true, "", "", "tyre:frontRight"),
            StageBadgeConfig("backLeft", true, "", "", "tyre:backLeft"),
            StageBadgeConfig("backRight", true, "", "", "tyre:backRight")
        )
    }
}

data class TelemetryFieldPreset(
    val key: String,
    val name: String,
    val defaultTitle: String,
    val defaultUnit: String,
    val defaultProgress: Boolean
)

data class ResolvedTelemetrySlot(
    val value: String,
    val bottomLabel: String,
    val progressPercent: Double?,
    val statusDotColor: Int?,
    val valueColor: Int
)

object HomeTopLayoutStore {
    private const val PREF = "home_top_layout"
    private const val KEY = "config.v1"

    val presets = listOf(
        TelemetryFieldPreset("auto_energy", "自动油量/电量（按车型适配）", "", "%", true),
        TelemetryFieldPreset("auto_range", "自动续航（按车型适配）", "", "km", false),
        TelemetryFieldPreset("fuel", "燃油油量", "油量", "%", true),
        TelemetryFieldPreset("battery", "动力电池电量", "电量", "%", true),
        TelemetryFieldPreset("range", "剩余续航 (mileageSurplus)", "续航", "km", false),
        TelemetryFieldPreset("electric_range", "纯电续航", "纯电", "km", false),
        TelemetryFieldPreset("cltc_range", "CLTC 纯电续航", "CLTC", "km", false),
        TelemetryFieldPreset("wltc_range", "WLTC 纯电续航", "WLTC", "km", false),
        TelemetryFieldPreset("odometer", "总里程", "里程", "km", false),
        TelemetryFieldPreset("average_fuel", "平均油耗", "油耗", "L", false),
        TelemetryFieldPreset("lock", "门锁状态", "车辆状态", "", false),
        TelemetryFieldPreset("air", "空调状态", "空调", "", false),
        TelemetryFieldPreset("engine", "发动机状态", "发动机", "", false),
        TelemetryFieldPreset("windows", "车窗状态", "车窗", "", false)
    )

    fun displayName(fieldKey: String): String {
        if (fieldKey.startsWith("tyre:")) {
            val map = mapOf("frontLeft" to "左前胎压", "frontRight" to "右前胎压", "backLeft" to "左后胎压", "backRight" to "右后胎压")
            val pos = fieldKey.removePrefix("tyre:")
            return "默认 · " + (map[pos] ?: pos) + "（兼容低压报警）"
        }
        if (fieldKey.startsWith("raw:")) return "原始字段 · " + fieldKey.removePrefix("raw:")
        return presets.firstOrNull { it.key == fieldKey }?.name ?: fieldKey
    }

    fun load(context: Context): HomeTopLayoutConfig {
        val raw = context.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString(KEY, null) ?: return HomeTopLayoutConfig()
        return runCatching {
            val j = JSONObject(raw)
            val carFirst = j.optBoolean("carFirst", false)
            val arr = j.optJSONArray("slots")
            val slots = if (arr != null) {
                (0 until arr.length()).map { i ->
                    val o = arr.getJSONObject(i)
                    TelemetrySlotConfig(
                        title = o.optString("title", ""),
                        unit = o.optString("unit", ""),
                        fieldKey = o.optString("fieldKey", "odometer"),
                        showProgress = o.optBoolean("showProgress", false)
                    )
                }.takeIf { it.size in 2..4 } ?: HomeTopLayoutConfig.defaultSlots
            } else HomeTopLayoutConfig.defaultSlots

            val badgeArr = j.optJSONArray("stageBadges")
            val badges = if (badgeArr != null) {
                (0 until badgeArr.length()).map { i ->
                    val o = badgeArr.getJSONObject(i)
                    val id = o.optString("id", "frontLeft")
                    StageBadgeConfig(
                        id = id,
                        enabled = o.optBoolean("enabled", true),
                        title = o.optString("title", ""),
                        unit = o.optString("unit", ""),
                        fieldKey = o.optString("fieldKey", "tyre:$id")
                    )
                }.takeIf { it.size == 4 } ?: HomeTopLayoutConfig.defaultStageBadges
            } else HomeTopLayoutConfig.defaultStageBadges

            HomeTopLayoutConfig(carFirst, slots, badges)
        }.getOrDefault(HomeTopLayoutConfig())
    }

    fun save(context: Context, config: HomeTopLayoutConfig) {
        val arr = JSONArray()
        config.slots.take(4).forEach { s ->
            arr.put(
                JSONObject()
                    .put("title", s.title)
                    .put("unit", s.unit)
                    .put("fieldKey", s.fieldKey)
                    .put("showProgress", s.showProgress)
            )
        }
        val badgeArr = JSONArray()
        config.stageBadges.take(4).forEach { b ->
            badgeArr.put(
                JSONObject()
                    .put("id", b.id)
                    .put("enabled", b.enabled)
                    .put("title", b.title)
                    .put("unit", b.unit)
                    .put("fieldKey", b.fieldKey)
            )
        }
        val j = JSONObject().put("carFirst", config.carFirst).put("slots", arr).put("stageBadges", badgeArr)
        context.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString(KEY, j.toString()).apply()
    }

    fun reset(context: Context) {
        context.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().remove(KEY).apply()
    }

    fun rawScalarFields(snapshot: JSONObject): List<Pair<String, String>> {
        val out = mutableListOf<Pair<String, String>>()
        val keys = snapshot.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            if (k.startsWith("_")) continue
            val v = snapshot.opt(k)
            if (v == null || v == JSONObject.NULL || v is JSONObject || v is JSONArray) continue
            val text = v.toString().trim()
            if (text.isNotEmpty() && text.length <= 80) out.add(k to text)
        }
        return out.sortedBy { it.first }
    }

    fun resolve(
        slot: TelemetrySlotConfig,
        car: JSONObject,
        snapshot: JSONObject,
        ui: UiKit
    ): ResolvedTelemetrySlot {
        val electric = VehiclePresentation.electric(car)
        val customTitle = slot.title.trim()
        val customUnit = slot.unit.trim()

        fun combine(baseTitle: String): String {
            val t = customTitle.ifEmpty { baseTitle }
            return when {
                customUnit.isEmpty() -> t
                t.isEmpty() -> customUnit
                else -> "$t $customUnit"
            }
        }

        var dotColor: Int? = null
        var valueColor: Int = ui.white
        val value: String
        val autoTitle: String

        if (slot.isRawField) {
            val rawKey = slot.rawFieldName
            val rawVal = snapshot.opt(rawKey)
            value = if (rawVal == null || rawVal == JSONObject.NULL || rawVal is JSONObject || rawVal is JSONArray) {
                "—"
            } else {
                rawVal.toString().trim().ifEmpty { "—" }
            }
            autoTitle = rawKey
        } else {
            when (slot.fieldKey) {
                "auto_energy" -> {
                    value = if (electric) VehiclePresentation.battery(snapshot) else VehiclePresentation.number(snapshot.opt("oilSurplus"), true)
                    autoTitle = if (electric) "电量" else "油量"
                }
                "auto_range" -> {
                    value = if (electric) VehiclePresentation.range(snapshot) else VehiclePresentation.number(snapshot.opt("mileageSurplus"))
                    autoTitle = if (electric) "纯电" else "续航"
                }
                "fuel" -> {
                    value = VehiclePresentation.number(snapshot.opt("oilSurplus"), true)
                    autoTitle = "油量"
                }
                "battery" -> {
                    value = VehiclePresentation.battery(snapshot)
                    autoTitle = "电量"
                }
                "range" -> {
                    value = VehiclePresentation.number(snapshot.opt("mileageSurplus"))
                    autoTitle = "续航"
                }
                "electric_range" -> {
                    value = VehiclePresentation.range(snapshot)
                    autoTitle = "纯电"
                }
                "cltc_range" -> {
                    value = VehiclePresentation.number(snapshot.opt("electricitymileageCltc"))
                    autoTitle = "CLTC"
                }
                "wltc_range" -> {
                    value = VehiclePresentation.number(snapshot.opt("electricitymileageWltc"))
                    autoTitle = "WLTC"
                }
                "odometer" -> {
                    value = VehiclePresentation.number(snapshot.opt("odometer"))
                    autoTitle = "里程"
                }
                "average_fuel" -> {
                    value = VehiclePresentation.averageFuel(snapshot)
                    autoTitle = "油耗"
                }
                "lock" -> {
                    val state = StatefulControl.state("LOCK", snapshot)
                    val color = when {
                        state.contains("已锁") -> ui.ready
                        state.contains("解锁") || state.contains("未锁") -> ui.orange
                        else -> ui.secondary
                    }
                    value = state.take(4)
                    dotColor = color
                    valueColor = color
                    autoTitle = "车辆状态"
                }
                "air" -> {
                    val state = StatefulControl.state("AIR", snapshot)
                    val color = when {
                        state.contains("已开") -> ui.mint
                        else -> ui.secondary
                    }
                    value = state.take(4)
                    dotColor = color
                    valueColor = if (state.contains("已开")) ui.mint else ui.white
                    autoTitle = "空调"
                }
                "engine" -> {
                    val state = StatefulControl.state("ENGINE", snapshot)
                    val color = when {
                        state.contains("运行") || state.contains("已启") -> ui.orange
                        else -> ui.secondary
                    }
                    value = state.take(4)
                    dotColor = color
                    valueColor = if (state.contains("运行") || state.contains("已启")) ui.orange else ui.white
                    autoTitle = "发动机"
                }
                "windows" -> {
                    value = (VehicleWindows.summary(snapshot) ?: "未知").take(4)
                    autoTitle = "车窗"
                }
                else -> {
                    val rawVal = snapshot.opt(slot.fieldKey)
                    value = if (rawVal == null || rawVal == JSONObject.NULL) "—" else rawVal.toString().trim().ifEmpty { "—" }
                    autoTitle = slot.fieldKey
                }
            }
        }

        val pct = if (slot.showProgress) value.toDoubleOrNull()?.coerceIn(0.0, 100.0) else null
        return ResolvedTelemetrySlot(
            value = value,
            bottomLabel = combine(autoTitle),
            progressPercent = pct,
            statusDotColor = dotColor,
            valueColor = valueColor
        )
    }

    private val lowCallKeys = mapOf(
        "frontLeft" to "lFrontTyreLowCall",
        "frontRight" to "rFrontTyreLowCall",
        "backLeft" to "lBackTyreLowCall",
        "backRight" to "rBackTyreLowCall"
    )
    private val wheelTitles = mapOf(
        "frontLeft" to "左前",
        "frontRight" to "右前",
        "backLeft" to "左后",
        "backRight" to "右后"
    )

    fun resolveStageBadge(
        badge: StageBadgeConfig,
        car: JSONObject,
        snapshot: JSONObject,
        tyreUnit: String,
        ui: UiKit,
        showTyreTemperature: Boolean = true
    ): ResolvedStageBadge {
        if (badge.fieldKey.startsWith("tyre:")) {
            val pos = badge.fieldKey.removePrefix("tyre:")
            val wheelName = badge.title.trim().ifEmpty { wheelTitles[pos] ?: pos }
            val tyre = TyreReading.from(snapshot).firstOrNull { it.id == pos }
            if (tyre?.pressureKPa != null) {
                val isLow = tyre.pressureKPa < 200.0 || tyre.warning == true
                return ResolvedStageBadge(
                    valueText = tyre.pressureText(tyreUnit),
                    unitText = tyreUnit,
                    subtitleText = if(showTyreTemperature) "$wheelName · ${tyre.temperatureText}" else wheelName,
                    dotColor = if (isLow) ui.orange else ui.ready,
                    isWarning = isLow
                )
            }
            if (tyre?.warning != null) {
                val isLow = tyre.warning
                return ResolvedStageBadge(
                    valueText = if (isLow) "低压报警" else "正常",
                    unitText = "",
                    subtitleText = "${wheelName}胎压",
                    dotColor = if (isLow) ui.orange else ui.ready,
                    isWarning = isLow
                )
            }
            val rawLow = lowCallKeys[pos]?.let { snapshot.optString(it).trim() }
            if (rawLow == "0" || rawLow == "1") {
                val isLow = rawLow == "1"
                return ResolvedStageBadge(
                    valueText = if (isLow) "低压报警" else "正常",
                    unitText = "",
                    subtitleText = "${wheelName}胎压",
                    dotColor = if (isLow) ui.orange else ui.ready,
                    isWarning = isLow
                )
            }
            return ResolvedStageBadge(
                valueText = "—",
                unitText = tyreUnit,
                subtitleText = "$wheelName · — ℃",
                dotColor = ui.secondary,
                isWarning = false
            )
        }

        val resolved = resolve(TelemetrySlotConfig(badge.title, "", badge.fieldKey, false), car, snapshot, ui)
        val unitText = badge.unit.trim()
        val hasValue = resolved.value != "—" && resolved.value != "未知"
        val dot = resolved.statusDotColor ?: if (hasValue) ui.ready else ui.secondary
        return ResolvedStageBadge(
            valueText = resolved.value,
            unitText = if (hasValue) unitText else "",
            subtitleText = resolved.bottomLabel,
            dotColor = dot,
            isWarning = resolved.statusDotColor == ui.orange
        )
    }
}
