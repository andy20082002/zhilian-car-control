package cn.wfsever.chery.blekey.transport

/** The scan-selection timeout must retire after a connect, even while pairing continues scanning. */
internal class ScanSelectionWindow {
    private var round: Long? = null
    fun begin(round: Long) { this.round = round }
    fun maySelect(round: Long): Boolean = this.round == round
    fun connectionStarted(round: Long) { if (this.round == round) this.round = null }
    fun cancel() { round = null }
}
