package cn.wfsever.chery.blekey.provisioning

/** App-wide interoperability values used by the current private iOS implementation.
 * These are not a user token, a vehicle key or permission to use a vehicle/service.
 * Explicitly injectable ProvisioningConfiguration remains available for other approved configurations.
 */
object CheryInterop {
    fun configuration() = ProvisioningConfiguration.standard(
        appId = "9b1668a095ad05c7",
        transportKey = "1234567887654321".toByteArray(Charsets.US_ASCII),
        applicationFingerprint = "C029D143F038AFACE6085CAAAF9AA0C6FE25E2AC"
    )
}
