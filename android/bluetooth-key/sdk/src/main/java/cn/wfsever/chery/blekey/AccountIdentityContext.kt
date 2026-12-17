package cn.wfsever.chery.blekey

import cn.wfsever.chery.blekey.protocol.PostAuth

/** Capture from the same logged-in Chery account and explicit vehicle-role response as the material.
 * No owner default, aggregate sdk.userId fallback, or role inference from labels is provided.
 */
class AccountIdentityContext(
    val vin: String,
    val accountPhone: String,
    val dtspUserId: String,
    val deviceId: String,
    val role: Int
) {
    init { require(accountPhone.matches(Regex("[0-9]{11}"))); require(role in 0..1) }
    internal fun payload(expectedVIN: String, expectedPhone: String, expectedDeviceID: String): ByteArray {
        require(vin == expectedVIN && accountPhone == expectedPhone && deviceId == expectedDeviceID) { "Identity account/recipient/vehicle mismatch" }
        return PostAuth.accountIdentity(role,dtspUserId,deviceId)
    }
    override fun toString() = "AccountIdentityContext([redacted])"
}
