package cn.wfsever.chery.blekey.protocol

/**
 * Ported from our Swift IngeekSessionCipher.swift and IngeekSessionMAC.swift (build265 tree).
 * Pure JCA AES/CBC/NoPadding and RFC4493; no vendor binary or native SDK dependency.
 */

import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
class ProtocolException(message: String) : IllegalArgumentException(message)
internal fun ensure(value: Boolean, message: String) {
    if (!value) throw ProtocolException(message)
}
internal fun Byte.u() = toInt() and 255
internal fun be16(a: ByteArray, i: Int) = (a[i].u() shl 8) or a[i+1].u()
fun hexBytes(text: String): ByteArray {
    ensure(text.length % 2 == 0 && text.all {
        it in "0123456789abcdefABCDEF"
    }, "Invalid hex")
    return text.chunked(2).map {
        it.toInt(16).toByte()
    }.toByteArray()
}
internal fun sha256(a: ByteArray) = MessageDigest.getInstance("SHA-256").digest(a)
object Crypto {
    fun aesCBC(key: ByteArray, input: ByteArray, iv: ByteArray = ByteArray(16), decrypt: Boolean = false): ByteArray {
        ensure(key.size == 16 || key.size == 32, "Invalid AES key width")
        ensure(iv.size == 16 && input.isNotEmpty() && input.size % 16 == 0, "Invalid AES input")
        return Cipher.getInstance("AES/CBC/NoPadding").run {
            init(if(decrypt) Cipher.DECRYPT_MODE else Cipher.ENCRYPT_MODE, SecretKeySpec(key,"AES"),IvParameterSpec(iv))
            doFinal(input)
        }
    }
    private fun shift(a: ByteArray): ByteArray {
        val b=ByteArray(16)
        for(i in 0..15) b[i]=((a[i].u() shl 1) or if(i<15) a[i+1].u() ushr 7 else 0).toByte()
        if(a[0].u() and 128 != 0) b[15]=(b[15].u() xor 0x87).toByte()
        return b
    }
    /** RFC4493 CMAC; session message is explicit RX/TX counter || ciphertext. */
    fun cmac(key: ByteArray, message: ByteArray): ByteArray {
        val k1=shift(aesCBC(key,ByteArray(16)))
        val k2=shift(k1)
        val n=maxOf(1,(message.size+15)/16)
        val full=message.isNotEmpty() && message.size%16==0
        val padded=message.copyOf(n*16)
        if(!full) padded[message.size]=0x80.toByte()
        val sub=if(full) k1 else k2
        for(i in 0..15) padded[(n-1)*16+i]=(padded[(n-1)*16+i].u() xor sub[i].u()).toByte()
        return aesCBC(key,padded).takeLast(16).toByteArray()
    }
    fun stripPadding(input: ByteArray): ByteArray {
        var end=input.size
        while(end>0 && input[end-1]==0.toByte()) end--
        ensure(end>0 && input[end-1].u()==128,"Invalid padding")
        return input.copyOf(end-1)
    }
}
class SessionCipher(key: ByteArray, initialCounter: ByteArray) {
    private val key=key.copyOf()
    private var counter=initialCounter.copyOf()
    init {
        ensure(key.size==16 || key.size==32,"Invalid key")
        ensure(counter.size==16,"Invalid counter")
    }
    val transmitCounter: ByteArray @Synchronized get()=counter.copyOf()
    @Synchronized fun seal(plaintext: ByteArray): ByteArray {
        ensure(plaintext.size<=239,"Plaintext exceeds session bound")
        val next=counter.copyOf()
        var carry=true
        for(i in 15 downTo 0) {
            if(!carry) break
            next[i]=(next[i].u()+1).toByte()
            carry=next[i]==0.toByte()
        }
        ensure(!carry,"Counter exhausted")
        val padded=(plaintext+byteArrayOf(0x80.toByte())).let {
            it.copyOf(((it.size+15)/16)*16)
        }
        val encrypted=Crypto.aesCBC(key,padded,Crypto.aesCBC(key,next))
        val tag=Crypto.cmac(key,next+encrypted)
        counter=next
        return encrypted+tag
    }
    fun open(packet: ByteArray, receiveCounter: ByteArray): ByteArray {
        ensure(receiveCounter.size==16,"Invalid receive counter")
        ensure(packet.size in 32..256 && packet.size%16==0,"Invalid encrypted envelope")
        val encrypted=packet.copyOfRange(0,packet.size-16)
        val actual=packet.copyOfRange(packet.size-16,packet.size)
        ensure(MessageDigest.isEqual(actual,Crypto.cmac(key,receiveCounter+encrypted)),"Invalid MAC")
        return Crypto.stripPadding(Crypto.aesCBC(key,encrypted,Crypto.aesCBC(key,receiveCounter),true))
    }
}
/** Legacy status channel: CMAC authenticates bytes, but a fixed peer counter cannot prove freshness. */
class StatusReceiver(private val cipher:SessionCipher,seed:ByteArray) {
    private val seed=seed.copyOf()
    private var lockedOffset:Int?=null
    private val seen=java.util.LinkedHashSet<List<Byte>>()
    data class Opened(val plaintext:ByteArray,val counterOffset:Int,val freshnessUnknown:Boolean=true)
    fun open(envelope:ByteArray):Opened? {
        val hash=sha256(envelope).toList()
        if(seen.contains(hash)) return null
        val candidates=(listOfNotNull(lockedOffset)+(0..8)).distinct()
        for(offset in candidates) {
            val counter=seed.copyOf()
            var valid=true
            repeat(offset) {
                var carry=true
                for(i in 15 downTo 0) {
                    if(!carry) break
                    counter[i]=(counter[i].u()+1).toByte()
                    carry=counter[i]==0.toByte()
                }
                if(carry) valid=false
            }
            if(!valid) continue
            val plain=try {
                cipher.open(envelope,counter)
            } catch(_:ProtocolException) {
                continue
            }
            lockedOffset=offset
            seen.add(hash)
            if(seen.size>100) seen.remove(seen.first())
            return Opened(plain,offset)
        }
        return null
    }
}
