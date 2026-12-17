package cn.wfsever.chery.blekey.protocol

/**
 * Ported from our Swift IngeekBLEFrame.swift and IngeekBLEFragmentation.swift.
 * Request and response fragmentation differ: every response fragment repeats six metadata bytes.
 */

data class Frame(val type:Int,val command:Int,val serial:Int,val payload:ByteArray,val declaredLength:Int=payload.size) {
    fun encode():ByteArray {
        ensure(type in 0..255 && command in 0..255 && serial in 0..65535 && declaredLength in 0..65535,"Invalid header")
        return byteArrayOf(type.toByte(),command.toByte(),(declaredLength ushr 8).toByte(),declaredLength.toByte(),(serial ushr 8).toByte(),serial.toByte())+payload
    }
    companion object {
        fun decode(packet:ByteArray):Frame {
            ensure(packet.size>=6,"Short frame")
            return Frame(packet[0].u(),packet[1].u(),be16(packet,4),packet.copyOfRange(6,packet.size),be16(packet,2))
        }
    }
}
object RequestFragmenter {
    fun fragment(body:ByteArray,type:Int,serial:Int,mtu:Int):List<ByteArray> {
        ensure(mtu>9 && body.size<=32767,"Invalid MTU/body")
        val capacity=mtu-9
        val count=maxOf(1,(body.size+capacity-1)/capacity)
        ensure(count<=15,"Too many fragments")
        return (0 until count).map {
            i-> val part=body.copyOfRange(i*capacity,minOf(body.size,(i+1)*capacity))
            Frame(type,if(count==1) 0xa1 else if(i==0) 0xf0+count else count-i,serial,part,if(i==0) body.size else part.size).encode()
        }
    }
}
data class ResponsePrefix(val raw:ByteArray) {
    init {
        ensure(raw.size==6,"Short response prefix")
    }
    val answerSerial get()=be16(raw,0)
    val requestType get()=raw[2].u()
    val stage get()=raw[3].u()
    val result get()=raw[4].u()
    val error get()=raw[5].u()
}
data class AssembledResponse(val type:Int,val outerSerial:Int,val prefixes:List<ResponsePrefix>,val content:ByteArray) {
    val prefix get()=prefixes.first()
}
class ResponseAssembler {
    private data class Stream(val type:Int,val serial:Int,val count:Int,val prefixes:MutableList<ResponsePrefix>,var content:ByteArray,var wireBytes:Int,var next:Int)
    private val streams=mutableMapOf<Int,Stream>()
    fun reset() {
        streams.clear()
    }
    fun observe(packet:ByteArray):AssembledResponse? {
        ensure(packet.size<=3000 && streams.values.sumOf {
            it.wireBytes
        }+packet.size<=32768,"Assembly resource bound")
        val f=Frame.decode(packet)
        ensure(f.payload.size>=6,"Short response prefix")
        val p=ResponsePrefix(f.payload.copyOf(6))
        ensure(p.error==0,"Peer protocol error ${p.error}")
        val body=f.payload.copyOfRange(6,f.payload.size)
        if(f.command==0xa1) {
            ensure(!streams.containsKey(f.serial) && f.declaredLength==f.payload.size,"Whole response mismatch")
            return AssembledResponse(f.type,f.serial,listOf(p),body)
        }
        if(f.command>0xf0) {
            val count=f.command-0xf0
            ensure(count in 2..15 && streams.size<4 && !streams.containsKey(f.serial),"Invalid stream start")
            streams[f.serial]=Stream(f.type,f.serial,count,mutableListOf(p),body,packet.size,count-1)
            return null
        }
        ensure(f.command in 1..14,"Unknown fragment marker")
        val s=streams[f.serial]?:throw ProtocolException("Orphan continuation")
        ensure(f.type==s.type && p.answerSerial==s.prefixes.first().answerSerial && p.requestType==s.prefixes.first().requestType,"Stream identity changed")
        ensure(f.command==s.next && s.prefixes.size<s.count,"Fragment countdown mismatch")
        s.prefixes.add(p)
        s.content+=body
        s.wireBytes+=packet.size
        if(f.command==1) {
            streams.remove(f.serial)
            return AssembledResponse(s.type,s.serial,s.prefixes.toList(),s.content)
        }
        s.next--
        return null
    }
}
