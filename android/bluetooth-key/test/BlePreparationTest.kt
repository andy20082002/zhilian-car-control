package io.github.cherycontrol

import cn.wfsever.chery.blekey.protocol.VehicleTarget
import cn.wfsever.chery.blekey.provisioning.ProvisioningFailure
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BlePreparationTest {
    @Test fun missingIdentifierUsesOneReadAndLocalIdentifierNeedsNoNetwork() {
        val calls = mutableListOf<String>()
        val read = { calls.add("read"); "123456789ABC" }
        val vin = "LVVAAAAAAAAAAAAAA"
        val listed = BlePreparation.target(fields().put("bleId","123456789ABC"),vin,null,{},read)
        assertTrue(calls.isEmpty())
        val fetched = BlePreparation.target(fields(),vin,null,{},read)
        assertEquals(listOf("read"),calls)
        assertEquals(listed.vin,fetched.vin)
        assertNotNull(fetched.validated())
    }

    @Test fun missingOrConflictingIdentifiersNeverStartUsingGuessedData() {
        val vin = "LVVAAAAAAAAAAAAAA"
        val missing = assertThrows(BlePreparation.Failure::class.java) {
            BlePreparation.target(fields(),vin,null,{}) { null }
        }
        assertEquals("IDENTIFIER_MISSING",missing.code)
        val conflict = fields().put("bleId","123456789ABC").put("bleMac","223456789ABC")
        val invalid = assertThrows(BlePreparation.Failure::class.java) {
            BlePreparation.target(conflict,vin,null,{}) { error("unexpected lookup") }
        }
        assertEquals(BlePreparationStage.VEHICLE_IDENTIFIER,invalid.stage)
    }

    @Test fun readOnlyLookupReportsNetworkFailureSeparatelyFromRejectedIdentity() {
        for ((kind,code) in listOf("transport-uncertain" to "TRANSPORT_UNCERTAIN","vehicle-mismatch" to "BINDING_MISMATCH")) {
            val result = assertThrows(BlePreparation.Failure::class.java) {
                BlePreparation.target(fields(),"LVVAAAAAAAAAAAAAA",null,{}) { throw ProvisioningFailure(kind) }
            }
            assertEquals(BlePreparationStage.CLOUD_IDENTIFIER,result.stage)
            assertEquals(code,result.code)
        }
    }

    private fun fields() = JSONObject().put("modelCode", "M1E").put("dkType", 1)
        .put("bleNamePrefix", "CHR").put("bleNameType", 1)
        .put("bleLocationType", 1).put("bleAdvertisingType", 1)

    @Test fun canonicalVehicleFieldsReachExistingValidator() {
        val car = fields()
        val oldMetadata = cn.wfsever.chery.blekey.protocol.VehicleMetadata(
            car.optString("modelCode"), 1, null, null, null, null, null)
        assertThrows(cn.wfsever.chery.blekey.protocol.ProtocolException::class.java) {
            VehicleTarget.fromVerifiedVehicleList("LVVAAAAAAAAAAAAAA", "123456789ABC", oldMetadata)
        }
        val metadata = BlePreparation.metadata(car)
        assertEquals("CHR", metadata.prefix)
        assertEquals(1, metadata.nameType)
        assertNotNull(metadata.legacyPreset)
        // The old short-key-only reader produced null fields and failed before BLE started.
        val target = VehicleTarget.fromVerifiedVehicleList("LVVAAAAAAAAAAAAAA", "123456789ABC", metadata)
        assertNotNull(target.validated())
    }
    @Test fun customerDataObjectAndStringAreAccepted() {
        for (nested in listOf<Any>(fields(), fields().toString())) {
            assertEquals("CHR", BlePreparation.metadata(JSONObject().put("customerData", nested)).prefix)
        }
    }
    @Test fun legacyAliasesStillWork() {
        val metadata = BlePreparation.metadata(JSONObject().put("nameType", "2").put("pairCodeType", "1").put("prefix", "CHR"))
        assertEquals(2, metadata.nameType)
        assertEquals(1, metadata.pairCodeType)
    }
    @Test fun conflictingMetadataIsNotSilentlyPreferred() {
        assertThrows(IllegalArgumentException::class.java) {
            BlePreparation.metadata(fields().put("nameType", 2))
        }
    }
    @Test fun identifiersNormalizeWithoutInventingMissingData() {
        val car = fields().put("bleMac", "12:34:56:78:9a:bc")
            .put("customerData", JSONObject().put("bleId", "123456789ABC"))
        assertEquals("123456789ABC", BlePreparation.listIdentifier(car))
        assertNull(BlePreparation.listIdentifier(fields()))
        assertThrows(IllegalArgumentException::class.java) {
            BlePreparation.listIdentifier(fields().put("bleId", "123456789ABC").put("bleMac", "223456789ABC"))
        }
    }
    @Test fun mismatchedProtocolFingerprintDoesNotReceivePresetDefaults() {
        val metadata = BlePreparation.metadata(fields().put("modelCode", "UNKNOWN").put("bleNamePrefix", "OTHER"))
        assertNull(metadata.legacyPreset)
        val logs = mutableListOf<String>()
        val error = assertThrows(BlePreparation.Failure::class.java) {
            BlePreparation.step(BlePreparationStage.TARGET_CONFIGURATION, logs::add) {
                VehicleTarget.fromVerifiedVehicleList("LVVAAAAAAAAAAAAAA", "123456789ABC", metadata)
            }
        }
        assertEquals("PAIRING_TYPE_MISSING", error.code)
        assertTrue(logs.last().contains("TARGET_CONFIGURATION"))
    }
    @Test fun arbitraryExceptionTextAndProvisioningKindNeverLeak() {
        val secret = "secret-phone-token-vin-raw-response"
        for (cause in listOf(IllegalStateException(secret), ProvisioningFailure(secret))) {
            val logs = mutableListOf<String>()
            val error = assertThrows(BlePreparation.Failure::class.java) {
                BlePreparation.step(BlePreparationStage.LOCAL_MATERIAL, logs::add) { throw cause }
            }
            assertFalse(logs.joinToString().contains(secret))
            assertFalse(error.message!!.contains(secret))
            assertTrue(logs.last().contains("LOCAL_MATERIAL"))
        }
    }
    @Test fun failedStepsDoNotReportCompletionOrRetry() {
        val logs = mutableListOf<String>()
        var attempts = 0
        assertThrows(BlePreparation.Failure::class.java) {
            BlePreparation.step(BlePreparationStage.CLOUD_IDENTIFIER, logs::add) {
                attempts++
                throw ProvisioningFailure("not-initialized")
            }
        }
        assertEquals(1, attempts)
        assertFalse(logs.any { it.contains("PREP_FINISHED") })
        assertTrue(logs.last().contains("SERVICE_NOT_INITIALIZED"))
    }
    @Test fun m1ephevRecognizesExistingVerifiedPreset() {
        val metadata = BlePreparation.metadata(fields().put("modelCode", "M1EPHEV"))
        val summary = BlePreparation.metadataSummary(metadata)
        assertTrue(summary.contains("model=M1EPHEV"))
        assertTrue(summary.contains("typeSource=EXISTING_VERIFIED_PRESET"))
        assertTrue(summary.contains("presetMismatch=NONE"))
        assertEquals("chery-m1ephev-android309-v1", metadata.legacyPreset)
        assertNull(metadata.pairCodeType)
    }
    @Test fun genericChrModelUsesGenericFallbackPreset() {
        val metadata = BlePreparation.metadata(fields().put("modelCode", "T1G_ANY"))
        val summary = BlePreparation.metadataSummary(metadata)
        assertTrue(summary.contains("model=OTHER"))
        assertTrue(summary.contains("typeSource=GENERIC_CHR_FALLBACK"))
        assertTrue(summary.contains("presetMismatch=NONE"))
        assertEquals("chery-generic-chr-v1", metadata.legacyPreset)
        assertNull(metadata.pairCodeType)
        val target = VehicleTarget.fromVerifiedVehicleList("LVVAAAAAAAAAAAAAA", "123456789ABC", metadata)
        assertEquals(2, target.pairCodeType)
        val overrideType1 = VehicleTarget.fromVerifiedVehicleList("LVVAAAAAAAAAAAAAA", "123456789ABC", metadata, pairCodeTypeOverride = 1)
        assertEquals(1, overrideType1.pairCodeType)
    }
    @Test fun configurationSummaryDoesNotLogArbitraryResponseStrings() {
        val sentinel = "PRIVATE_ACCOUNT_TOKEN_RESPONSE"
        val metadata = BlePreparation.metadata(fields().put("modelCode", sentinel).put("bleNamePrefix", sentinel))
        val summary = BlePreparation.metadataSummary(metadata)
        assertFalse(summary.contains(sentinel))
        assertTrue(summary.contains("model=OTHER"))
        assertTrue(summary.contains("prefix=OTHER"))
    }
    @Test fun explicitTypeSourceAndAllMismatchesAreVisible() {
        val metadata = BlePreparation.metadata(fields().put("dkType", 2).put("bleNameType", 2).put("pairCodeType", 9))
        val summary = BlePreparation.metadataSummary(metadata)
        assertTrue(summary.contains("typeSource=EXPLICIT_VEHICLE_FIELD"))
        assertTrue(summary.contains("pairCodeType=9"))
        assertTrue(summary.contains("DK_TYPE"))
        assertTrue(summary.contains("NAME_TYPE"))
        assertTrue(summary.contains("PAIRING_TYPE"))
    }

}
