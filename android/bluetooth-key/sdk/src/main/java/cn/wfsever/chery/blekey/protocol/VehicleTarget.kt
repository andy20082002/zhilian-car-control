package cn.wfsever.chery.blekey.protocol

/**
 * Ported from our build265 SelfPairing.swift and PairCode.swift.
 * Model presets require exact metadata and verified-list provenance. No display-name/model-prefix inference.
 */

import java.util.Locale
data class VehicleMetadata(val modelCode:String?, val dkType:Int?, val prefix:String?,val nameType:Int?,val locationType:Int?,val advertisingType:Int?,val pairCodeType:Int?) {
    val legacyPreset: String? get() {
        if(dkType!=1 || prefix!="CHR" || nameType!=1 || locationType!=1 || advertisingType!=1 || (pairCodeType!=null && pairCodeType!=1 && pairCodeType!=2)) return null
        return when(modelCode) {
            "M1E"->"chery-m1e-android309-v1"
            "M1EFL1"->"chery-m1efl1-android309-v1"
            "M1EPHEV"->"chery-m1ephev-android309-v1"
            else->"chery-generic-chr-v1"
        }
    }
}
/** Caller must source metadata from the successful Chery vehicle-list read, never display labels. */
class VehicleTarget(val vin:String, rawIdentifier:String, val advertisedName:String, val pairCodeType:Int, val metadata:VehicleMetadata, val verifiedVehicleList:Boolean=false) {
    val rawIdentifier=normalize(rawIdentifier)
    fun validated():VehicleTarget {
        ensure(vin.matches(Regex("[A-HJ-NPR-Z0-9]{17}")),"Invalid VIN")
        ensure(advertisedName==deriveAdvertisedName(rawIdentifier),"Target suffix mismatch")
        ensure(pairCodeType==1 || pairCodeType==2,"Unsupported pairing type")
        if(metadata.nameType!=2) ensure(verifiedVehicleList && metadata.legacyPreset!=null && (pairCodeType==1 || pairCodeType==2),"Unsupported name type/provenance")
        ensure(metadata.pairCodeType==null || metadata.pairCodeType==pairCodeType,"Pairing configuration conflict")
        return this
    }
    override fun toString()="VehicleTarget([redacted])"
    companion object {
        fun normalize(raw:String):String {
            ensure(raw.all { it.code < 128 },"Invalid raw identifier")
            var text = raw.trim().uppercase(Locale.ROOT).removePrefix("0X")
            if (':' in text || '-' in text) {
                val separator = if (':' in text) ':' else '-'
                val groups = text.split(separator)
                ensure(groups.size == 6 && groups.all { it.matches(Regex("[0-9A-F]{2}")) },"Invalid MAC groups")
                text = groups.joinToString("")
            }
            ensure(text.matches(Regex("[0-9A-F]{12}")) && text != "000000000000" && text != "FFFFFFFFFFFF","Invalid raw identifier")
            return text
        }
        fun deriveAdvertisedName(raw: String): String = "CHR" + sha256(hexBytes(normalize(raw)))
            .take(6).joinToString("") { "%02X".format(it.u()) }
        /** Metadata must be the same vehicle's successful Chery list response, never a display label. */
        fun fromVerifiedVehicleList(vin: String, rawIdentifier: String, metadata: VehicleMetadata, pairCodeTypeOverride: Int? = null): VehicleTarget {
            val type = metadata.pairCodeType ?: pairCodeTypeOverride ?: if (metadata.legacyPreset != null) 2 else throw ProtocolException("Missing pairing type")
            return VehicleTarget(vin,rawIdentifier,deriveAdvertisedName(rawIdentifier),type,metadata,true).validated()
        }
    }
}
object PairCode {
    /** Input is manufacturer payload first four bytes, NOT the complete Android scan record. */
    fun calculate(manufacturerData:ByteArray,target:VehicleTarget):String {
        target.validated()
        ensure(manufacturerData.size>=4,"Short manufacturer data")
        val input=manufacturerData.copyOf(4)
        val key=when(target.pairCodeType) {
            1->{
                input.reverse()
                hexBytes("aac71eeb")
            }
            2->sha256(sha256(hexBytes(target.rawIdentifier))).copyOf(4)
            else->throw ProtocolException("Unsupported pairing type")
        }
        val encoded=ByteArray(4) {
            (input[it].u() xor key[it].u()).toByte()
        }
        var result=((encoded[1].u() shl 16) or (encoded[2].u() shl 8) or encoded[3].u())%1000000
        ensure(result!=0,"Non-deterministic native fallback refused")
        if(result<100000) result+=100000
        return result.toString().padStart(6,'0')
    }
    fun littleEndianBytes(code:String):ByteArray {
        ensure(code.matches(Regex("[0-9]{6}")) && code.toInt() in 100000..999999,"Invalid passkey")
        val n=code.toInt()
        return byteArrayOf(n.toByte(),(n ushr 8).toByte(),(n ushr 16).toByte(),(n ushr 24).toByte())
    }
}
