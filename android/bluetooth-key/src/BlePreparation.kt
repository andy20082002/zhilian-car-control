package io.github.cherycontrol

import cn.wfsever.chery.blekey.protocol.VehicleMetadata
import cn.wfsever.chery.blekey.protocol.VehicleTarget
import cn.wfsever.chery.blekey.provisioning.ProvisioningFailure
import org.json.JSONObject
import java.io.IOException
import java.security.GeneralSecurityException

enum class BlePreparationStage {
    LOCAL_CONTEXT, VEHICLE_METADATA, VEHICLE_IDENTIFIER, CLOUD_IDENTIFIER,
    TARGET_CONFIGURATION, LOCAL_IDENTITY, LOCAL_MATERIAL, CLIENT_START
}

/** Fixed codes only: exception messages, response bodies and identifiers never enter reports. */
internal object BlePreparation {
    class Failure(val stage: BlePreparationStage, val code: String) : Exception("${stage.name}:$code")

    fun code(error: Exception): String = when (error) {
        is Failure -> error.code
        is ProvisioningFailure -> when {
            error.kind == "not-initialized" -> "SERVICE_NOT_INITIALIZED"
            error.kind == "transport-uncertain" -> "TRANSPORT_UNCERTAIN"
            error.kind in setOf("binding-mismatch", "account-mismatch", "vehicle-mismatch") -> "BINDING_MISMATCH"
            error.kind == "conflicting-identifiers" -> "IDENTIFIER_CONFLICT"
            error.kind == "uncertain" -> "SERVICE_RESULT_UNCERTAIN"
            error.kind == "initialization-already-attempted" -> "INIT_ALREADY_ATTEMPTED"
            error.kind == "download-already-attempted" -> "DOWNLOAD_ALREADY_ATTEMPTED"
            error.kind == "existing-material" -> "MATERIAL_ALREADY_EXISTS"
            error.kind.startsWith("http-") -> "SERVICE_HTTP_${error.kind.removePrefix("http-")}"
            error.kind.startsWith("business-") -> "SERVICE_BIZ_${error.kind.removePrefix("business-")}"
            else -> "SERVICE_REJECTED"
        }
        is cn.wfsever.chery.blekey.protocol.ProtocolException -> when (error.message) {
            "Missing pairing type" -> "PAIRING_TYPE_MISSING"
            "Unsupported name type/provenance" -> "NAME_CONFIGURATION_UNSUPPORTED"
            "Unsupported pairing type" -> "PAIRING_TYPE_UNSUPPORTED"
            "Pairing configuration conflict" -> "PAIRING_CONFIGURATION_CONFLICT"
            "Invalid raw identifier", "Invalid MAC groups" -> "IDENTIFIER_INVALID"
            else -> "TARGET_CONFIGURATION_INVALID"
        }
        is GeneralSecurityException -> "LOCAL_CRYPTO_FAILURE"
        is SecurityException -> "ACCESS_DENIED"
        is IOException -> "IO_FAILURE"
        is org.json.JSONException -> "RESPONSE_FORMAT_INVALID"
        is IllegalArgumentException -> "INVALID_ARGUMENT"
        is IllegalStateException -> "LOCAL_STATE_INVALID"
        else -> "UNEXPECTED_FAILURE"
    }

    fun <T> step(stage: BlePreparationStage, record: (String) -> Unit, work: () -> T): T {
        val started = System.nanoTime()
        record("PREP_STARTED stage=${stage.name}")
        try {
            val result = work()
            record("PREP_FINISHED stage=${stage.name}")
            return result
        } catch (error: Exception) {
            val code = code(error)
            record("PREP_FAILED stage=${stage.name} code=$code elapsedMs=${(System.nanoTime() - started) / 1_000_000}")
            throw Failure(stage, code)
        }
    }

    private fun sources(car: JSONObject): List<JSONObject> {
        val customer = when (val value = car.opt("customerData")) {
            null, JSONObject.NULL -> null
            is JSONObject -> value
            is String -> if (value.isBlank()) null else JSONObject(value)
            else -> throw IllegalArgumentException("Invalid customer data")
        }
        return listOfNotNull(car, customer)
    }

    private fun text(car: JSONObject, vararg keys: String): String? {
        val values = sources(car).flatMap { source -> keys.mapNotNull { key ->
            if (!source.has(key) || source.isNull(key)) null else {
                val value = source.get(key)
                require(value is String || value is Number)
                value.toString().trim().takeIf { it.isNotEmpty() }
            }
        } }.distinct()
        require(values.size <= 1) { "Conflicting metadata" }
        return values.singleOrNull()
    }

    fun metadata(car: JSONObject): VehicleMetadata {
        fun number(vararg keys: String): Int? = text(car, *keys)?.let {
            it.toIntOrNull() ?: throw IllegalArgumentException("Invalid numeric metadata")
        }
        return VehicleMetadata(
            text(car, "modelCode"), number("dkType"), text(car, "bleNamePrefix", "prefix"),
            number("bleNameType", "nameType"), number("bleLocationType", "locationType"),
            number("bleAdvertisingType", "advertisingType"), number("pairCodeType")
        )
    }

    fun listIdentifier(car: JSONObject): String? {
        val values = sources(car).flatMap { source -> listOf("bleMac", "bleId").mapNotNull { key ->
            if (!source.has(key) || source.isNull(key)) null else {
                val raw = source.get(key)
                require(raw is String)
                raw.trim().takeIf { it.isNotEmpty() }?.let(VehicleTarget::normalize)
            }
        } }.distinct()
        require(values.size <= 1) { "Conflicting identifiers" }
        return values.singleOrNull()
    }

    fun target(car: JSONObject, vin: String, overrideType: Int?, record: (String) -> Unit,
               readIdentifier: () -> String?): VehicleTarget {
        val metadata = step(BlePreparationStage.VEHICLE_METADATA,record) { metadata(car) }
        record(metadataSummary(metadata))
        val listed = step(BlePreparationStage.VEHICLE_IDENTIFIER,record) { listIdentifier(car) }
        val raw = listed ?: step(BlePreparationStage.CLOUD_IDENTIFIER,record) {
            readIdentifier() ?: throw Failure(BlePreparationStage.CLOUD_IDENTIFIER,"IDENTIFIER_MISSING")
        }
        record(if (listed != null) "IDENTIFIER_SOURCE_VEHICLE_LIST" else "IDENTIFIER_SOURCE_CLOUD")
        return step(BlePreparationStage.TARGET_CONFIGURATION,record) {
            VehicleTarget.fromVerifiedVehicleList(vin,raw,metadata,overrideType)
        }
    }

    /** Enumerated configuration only; never raw vehicle/account identifiers or arbitrary strings. */
    fun metadataSummary(metadata: VehicleMetadata): String {
        val model = when (metadata.modelCode) {
            null -> "MISSING"
            "M1E", "M1EFL1", "M1EPHEV" -> metadata.modelCode
            else -> "OTHER"
        }
        val prefix = when (metadata.prefix) { null -> "MISSING"; "CHR" -> "CHR"; else -> "OTHER" }
        fun number(value: Int?): String = when {
            value == null -> "MISSING"
            value in 0..255 -> value.toString()
            else -> "OUT_OF_RANGE"
        }
        val mismatches = buildList {
            if (metadata.dkType != 1) add("DK_TYPE")
            if (metadata.prefix != "CHR") add("PREFIX")
            if (metadata.nameType != 1) add("NAME_TYPE")
            if (metadata.locationType != 1) add("LOCATION_TYPE")
            if (metadata.advertisingType != 1) add("ADVERTISING_TYPE")
            if (metadata.pairCodeType != null && metadata.pairCodeType !in 1..2) add("PAIRING_TYPE")
        }
        val source = when {
            metadata.pairCodeType != null -> "EXPLICIT_VEHICLE_FIELD"
            metadata.legacyPreset == "chery-generic-chr-v1" -> "GENERIC_CHR_FALLBACK"
            metadata.legacyPreset != null -> "EXISTING_VERIFIED_PRESET"
            else -> "UNAVAILABLE"
        }
        return "METADATA_CONFIG model=$model dkType=${number(metadata.dkType)} prefix=$prefix" +
            " nameType=${number(metadata.nameType)} locationType=${number(metadata.locationType)}" +
            " advertisingType=${number(metadata.advertisingType)} pairCodeType=${number(metadata.pairCodeType)}" +
            " typeSource=$source presetMismatch=${mismatches.joinToString(",").ifEmpty { "NONE" }}"
    }
}
