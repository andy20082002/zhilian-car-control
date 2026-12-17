package cn.wfsever.chery.blekey.protocol

/**
 * Ported from our build264 SelfKeyPostAuthProtocol.swift and SelfKeyAccountContext.makeTLV.
 * Account 80 uses raw E0/E1 TLV, never generic fixed result offsets. Login fields remain explicit.
 */

enum class PostAuthKind(val requestType:Int,val action:Int) {
    ACCOUNT_IDENTITY(4,128), LOGIN_V1(6,84)
}
enum class Outcome {
    CONFIRMED,PENDING,REJECTED,UNKNOWN
}
data class PostAuthReply(val outcome:Outcome,val result:Int,val reason:Int,val action:Int,val stage:Int,val metadataResult:Int,val duplicate:Boolean=false)
object PostAuth {
    fun accountIdentity(role:Int,userID:String,deviceID:String):ByteArray {
        ensure(role in 0..1,"Invalid role")
        ensure(listOf(userID,deviceID).all {
            it.matches(Regex("[A-Za-z0-9_.-]{1,120}"))
        },"Invalid identity")
        val u=userID.toByteArray(Charsets.UTF_8)
        val d=deviceID.toByteArray(Charsets.UTF_8)
        val size=7+u.size+d.size
        ensure(size+2<=239,"Identity too long")
        return byteArrayOf(0x80.toByte(),size.toByte(),0x10,1,role.toByte(),0x11,u.size.toByte())+u+byteArrayOf(0x12,d.size.toByte())+d
    }
    fun loginV1(phone:String,accountType:Int,permission:Int,brand:ByteArray,model:ByteArray,calibration:ByteArray,virtualToken:ByteArray):ByteArray {
        ensure(phone.matches(Regex("[0-9]{11}")) && accountType in 0..15 && permission in 0..15,"Invalid login flags/phone")
        ensure(brand.size<=16 && model.size<=24 && calibration.isNotEmpty() && calibration.size<=181 && virtualToken.size in 1..4,"Missing/invalid explicit login fields")
        val body=phone.toByteArray(Charsets.US_ASCII)+byteArrayOf(((accountType shl 4) or permission).toByte())+brand.copyOf(16)+model.copyOf(24)+calibration+virtualToken.copyOf(4)
        ensure(body.size+2<=239,"Login exceeds session limit")
        return byteArrayOf(0x54,body.size.toByte())+body
    }
    fun parseAccount(bytes:ByteArray):Pair<Int,Int> = parseResult(bytes, 128)

    internal fun parseResult(bytes: ByteArray, action: Int): Pair<Int, Int> {
        ensure(bytes.size>=5 && bytes[0].u()==action && bytes[1].u()==bytes.size-2,"Invalid result TLV envelope")
        var i=2
        var result:Int?=null
        var reason:Int?=null
        while(i<bytes.size) {
            ensure(bytes.size-i>=2,"Truncated TLV")
            val tag=bytes[i++].u()
            val length=bytes[i++].u()
            ensure(length<=bytes.size-i,"TLV overflow")
            when(tag) {
                0xe0->{
                    ensure(result==null && length==1,"Duplicate/invalid result")
                    result=bytes[i].u()
                }
                0xe1->{
                    ensure(reason==null && length>=1,"Duplicate/invalid reason")
                    reason=bytes[i].u()
                }
            }
            i+=length
        }
        return Pair(result?:throw ProtocolException("Missing result"),reason?:0)
    }
}
class PostAuthTransaction(val kind:PostAuthKind,val serial:Int,private val cipher:SessionCipher,receiveCounter:ByteArray) {
    private val receiveCounter=receiveCounter.copyOf()
    private val sealedCounter=cipher.transmitCounter
    private val seen=mutableMapOf<List<Byte>,PostAuthReply>()
    var complete=false
    private set
    fun receive(response:AssembledResponse):PostAuthReply {
        val p=response.prefix
        ensure(response.type==0x90 || response.type==0x64,"Not ACK")
        ensure(p.answerSerial==serial && p.requestType==kind.requestType && response.prefixes.all {
            it.error==0
        },"Unrelated/error ACK")
        ensure(cipher.transmitCounter.contentEquals(sealedCounter),"Concurrent TX changed counter")
        val plain=cipher.open(response.content,receiveCounter)
        ensure(plain.size>=3 && plain[0].u()==kind.action,"Wrong/truncated action")
        val key=(p.raw+response.content).toList()
        seen[key]?.let {
            return it.copy(duplicate=true)
        }
        ensure(!complete,"Transaction already complete")
        val pair=if(kind==PostAuthKind.ACCOUNT_IDENTITY) PostAuth.parseAccount(plain) else Pair(plain[2].u(),0)
        val outcome=if(kind==PostAuthKind.ACCOUNT_IDENTITY) {
            if(pair.first==1) Outcome.CONFIRMED else Outcome.REJECTED
        } else when(pair.first) {
            0xf3->Outcome.CONFIRMED
            0x5a->Outcome.PENDING
            0x3f->Outcome.REJECTED
            else->Outcome.UNKNOWN
        }
        val reply=PostAuthReply(outcome,pair.first,pair.second,kind.action,p.stage,p.result)
        seen[key]=reply
        complete=outcome==Outcome.CONFIRMED || outcome==Outcome.REJECTED
        return reply
    }
}
