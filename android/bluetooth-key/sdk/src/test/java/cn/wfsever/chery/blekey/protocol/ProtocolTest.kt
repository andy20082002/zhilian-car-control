package cn.wfsever.chery.blekey.protocol
import org.junit.Assert.*
import org.junit.Test
class ProtocolTest {
    private fun reject(block:()->Unit) {
        try {
            block()
            fail("Expected rejection")
        } catch(_:ProtocolException) {
        }
    }
    private fun target(model:String="M1E",verified:Boolean=true)=VehicleTarget("LVTDB21B5ND000001","001122334455","CHR"+sha256(hexBytes("001122334455")).take(6).joinToString(""){
        "%02X".format(it.u())
    },2,VehicleMetadata(model,1,"CHR",1,1,1,null),verified)
    @Test fun rfc4493() {
        val key=hexBytes("2b7e151628aed2a6abf7158809cf4f3c")
        assertArrayEquals(hexBytes("bb1d6929e95937287fa37d129b756746"),Crypto.cmac(key,byteArrayOf()))
        assertArrayEquals(hexBytes("070a16b46b4d4144f79bdd9dd04a287c"),Crypto.cmac(key,hexBytes("6bc1bee22e409f96e93d7e117393172a")))
    }
    @Test fun independentOpenSSLReceiveC0AndBadMAC() {
        // Cross-language Swift build264 fixture, independently produced using OpenSSL.
        val envelope=hexBytes("7f2bc63928c9bae6c292ef7c2c15e4766fd97a8b37c4151dbf0ce360f2675cd5")
        val cipher=SessionCipher(ByteArray(16){
            0x42
        },ByteArray(16))
        cipher.seal(byteArrayOf(1))
        assertArrayEquals(hexBytes("8003e00101"),cipher.open(envelope,ByteArray(16)))
        reject {
            cipher.open(envelope,cipher.transmitCounter)
        }
        reject {
            cipher.open(envelope.copyOf().also {
                it[3]=(it[3].u() xor 1).toByte()
            },ByteArray(16))
        }
    }
    @Test fun sealOpenAndCounter() {
        val c=SessionCipher(ByteArray(32){
            3
        },ByteArray(16))
        val p=c.seal(hexBytes("8003e00101"))
        assertEquals(1,c.transmitCounter.last().u())
        assertArrayEquals(hexBytes("8003e00101"),c.open(p,c.transmitCounter))
        reject {
            SessionCipher(ByteArray(16),ByteArray(16){
                (-1).toByte()
            }).seal(byteArrayOf())
        }
    }
    @Test fun strictAccountTLV() {
        assertEquals(Pair(1,0),PostAuth.parseAccount(hexBytes("8003e00101")))
        assertEquals(Pair(3,224),PostAuth.parseAccount(hexBytes("8006e00103e101e0")))
        assertEquals(Pair(2,0),PostAuth.parseAccount(hexBytes("8003e00102")))
        for(hex in listOf("8003e001","8004e00101","8003e10101","8006e00101e00101","8005e0020100","8006e00101e10000","8007e00101e10101e1")) reject {
            PostAuth.parseAccount(hexBytes(hex))
        }
    }
    @Test fun transactionUsesTLVNotLengthAndRejectsWrongIdentity() {
        val c=SessionCipher(ByteArray(16){
            0x42
        },ByteArray(16))
        c.seal(byteArrayOf(1))
        val tx=PostAuthTransaction(PostAuthKind.ACCOUNT_IDENTITY,1,c,ByteArray(16))
        val r=AssembledResponse(0x64,99,listOf(ResponsePrefix(hexBytes("000104fb0200"))),hexBytes("7f2bc63928c9bae6c292ef7c2c15e4766fd97a8b37c4151dbf0ce360f2675cd5"))
        assertEquals(Outcome.CONFIRMED,tx.receive(r).outcome)
        assertTrue(tx.receive(r).duplicate)
        reject {
            tx.receive(r.copy(prefixes=listOf(ResponsePrefix(hexBytes("000204fb0200")))))
        }
        reject {
            tx.receive(r.copy(prefixes=listOf(ResponsePrefix(hexBytes("000106fb0200")))))
        }
        c.seal(byteArrayOf(2))
        reject {
            tx.receive(r)
        }
    }
    @Test fun exactMetadataAndTarget() {
        assertNotNull(target().validated())
        assertNotNull(target("M1EFL1").validated())
        assertNotNull(target("M1EPHEV").validated())
        for(m in listOf("T1G","T26","UNKNOWN")) {
            assertNotNull(target(m).validated())
            assertEquals("chery-generic-chr-v1", VehicleMetadata(m,1,"CHR",1,1,1,null).legacyPreset)
        }
        reject {
            target(verified=false).validated()
        }
        val t=target()
        reject {
            VehicleTarget(t.vin,t.rawIdentifier,"CHR000000000000",2,t.metadata,true).validated()
        }
        assertNull(VehicleMetadata("M1EFL1",1,"CHR",1,null,1,null).legacyPreset)
        assertNull(VehicleMetadata("T1G",2,"CHR",1,1,1,null).legacyPreset)
        assertNull(VehicleMetadata("T1G",1,"OTHER",1,1,1,null).legacyPreset)
    }
    @Test fun pairingTypesAndZeroFallback() {
        val t=target()
        val input=hexBytes("0102030405")
        val key=sha256(sha256(hexBytes(t.rawIdentifier)))
        val n=(((2 xor key[1].u()) shl 16) or ((3 xor key[2].u()) shl 8) or (4 xor key[3].u()))%1000000
        assertEquals((if(n<100000)n+100000 else n).toString(),PairCode.calculate(input,t))
        val type1=VehicleTarget(t.vin,t.rawIdentifier,t.advertisedName,1,VehicleMetadata(null,1,"CHR",2,null,null,1))
        val expected=(((3 xor 0xc7) shl 16) or ((2 xor 0x1e) shl 8) or (1 xor 0xeb))%1000000
        assertEquals((if(expected<100000)expected+100000 else expected).toString(),PairCode.calculate(input,type1))
        reject {
            PairCode.calculate(key.copyOf(4),t)
        }
        assertArrayEquals(byteArrayOf(0x40,0xe2.toByte(),1,0),PairCode.littleEndianBytes("123456"))
    }
    @Test fun fragmentationAndRepeatedMetadata() {
        val frames=RequestFragmenter.fragment(ByteArray(40){
            it.toByte()
        },4,3,23)
        assertEquals(3,frames.size)
        assertEquals(0xf3,Frame.decode(frames[0]).command)
        assertEquals(2,Frame.decode(frames[1]).command)
        assertEquals(1,Frame.decode(frames[2]).command)
        val prefix=hexBytes("000304fb0200")
        val assembler=ResponseAssembler()
        assertNull(assembler.observe(Frame(0x64,0xf2,9,prefix+byteArrayOf(1,2),10).encode()))
        val result=assembler.observe(Frame(0x64,1,9,prefix+byteArrayOf(3,4)).encode())!!
        assertArrayEquals(byteArrayOf(1,2,3,4),result.content)
        assertEquals(2,result.prefixes.size)
        reject {
            assembler.observe(Frame(0x64,1,9,prefix).encode())
        }
        assembler.observe(Frame(0x64,0xf3,9,prefix).encode())
        reject {
            assembler.observe(Frame(0x64,1,9,prefix).encode())
        }
    }
    private fun verifiedFixture(): ProtocolEngine {
        val root=ByteArray(16){
            0x42
        }
        val random={
            n:Int -> ByteArray(n){
                (it+1).toByte()
            }
        }
        val engine=ProtocolEngine(target(),SessionMaterial(root,byteArrayOf(1,2)),mtu=247,entropy=random)
        assertEquals(0xff,Frame.decode(engine.start(0).outbound.single()).type)
        val capability=Frame(0x90,0xa1,44,hexBytes("0000fffb0000")).encode()
        assertEquals(2,Frame.decode(engine.receive(capability,1).outbound.single()).type)
        val challenge=ByteArray(24){
            (it+20).toByte()
        }
        val encrypted=Crypto.aesCBC(root,challenge+byteArrayOf(0x80.toByte())+ByteArray(7))
        val sessionRequest=engine.receive(Frame(0x90,0xa1,45,hexBytes("000102fb0000")+encrypted).encode(),2).outbound.single()
        val plain=Crypto.aesCBC(root,Frame.decode(sessionRequest).payload,decrypt=true)
        assertArrayEquals(challenge,plain.copyOf(24))
        val reply=challenge+ByteArray(8){
            (it+1).toByte()
        }+ByteArray(32){
            7
        }+byteArrayOf(0x80.toByte())+ByteArray(15)
        val verified=engine.receive(Frame(0x90,0xa1,46,hexBytes("000203fb0000")+Crypto.aesCBC(root,reply)).encode(),3)
        assertTrue(verified.events.contains(ProtocolEvent.SessionVerified))
        assertEquals(EngineState.VERIFIED,engine.state)
        return engine
    }

    @Test fun syntheticHandshakeFullFlow() {
        val engine = verifiedFixture()
        assertTrue(engine.sendAccountIdentity(PostAuth.accountIdentity(0,"synthetic","device"),4).outbound.isNotEmpty())
        // A whole ACK can arrive while the adapter is assembling a separate status stream.
        val identityAck = Frame(0x64, 0xa1, 93, hexBytes("000304fb0200") + ByteArray(32)).encode()
        assertTrue(engine.isExpectedResponse(identityAck))
        assertEquals(EngineState.ACCOUNT_PENDING, engine.state)
        assertFalse(engine.isExpectedResponse(identityAck.copyOf().also { it[8] = 6 }))

    }
    @Test fun syntheticReceiptsAreDistinctFromStatusAndDeliveredOnce() {
        // In-memory peer for verifiedFixture only. No Bluetooth transport or real vehicle material.
        val engine = verifiedFixture()
        val local = ByteArray(32) { (it + 1).toByte() }
        val key = sha256(ByteArray(32) { 7 } + local + byteArrayOf(0,0,0,1)).copyOfRange(16,32)
        val seed = local.copyOf(8) + ByteArray(8) { (it + 20).toByte() }
        fun response(raw: String): ByteArray {
            val plain = (hexBytes(raw) + byteArrayOf(0x80.toByte())).copyOf(16)
            val data = Crypto.aesCBC(key, plain, Crypto.aesCBC(key, seed))
            return data + Crypto.cmac(key, seed + data)
        }
        var time = 10L
        for ((raw, expected) in listOf("4203e00101" to Outcome.CONFIRMED,
            "4206e00100e10103" to Outcome.REJECTED, "4203e00102" to Outcome.UNKNOWN)) {
            val request = engine.sendControlAwaitReceipt(hexBytes("4203010100"), time++)
            val serial = Frame.decode(request.outbound.single()).serial
            engine.outboundAcknowledged(time++)
            val status = Frame(0x10, 0xa1, 9, response("1001")).encode()
            assertFalse(engine.receive(status, time++).events.any { it is ProtocolEvent.ControlReceipt })
            assertEquals(EngineState.CONTROL_PENDING, engine.state)
            val prefix = byteArrayOf(0, serial.toByte(), 4, 0xfb.toByte(), 2, 0)
            val packet = Frame(0x90, 0xa1, 8, prefix + response(raw)).encode()
            val ack = engine.receive(packet, time++).events.single() as ProtocolEvent.ControlReceipt
            assertEquals(expected, ack.outcome)
            if (expected == Outcome.REJECTED) assertEquals(3, ack.reason)
            assertEquals(EngineState.VERIFIED, engine.state)
            assertEquals(ProtocolEvent.Ignored, engine.receive(packet, time++).events.single())
        }
    }

    @Test fun controlWaitsForCompleteWriteAndMatchingReceipt() {
        val engine = verifiedFixture()
        val request = engine.sendControlAwaitReceipt(hexBytes("4203010100"), 5)
        val serial = Frame.decode(request.outbound.single()).serial
        assertEquals(EngineState.CONTROL_PENDING, engine.state)
        reject { engine.sendControlAwaitReceipt(hexBytes("4203010100"), 6) }
        engine.tick(12_000)
        engine.outboundAcknowledged(12_000)
        val unrelated = Frame(0x90, 0xa1, 7, byteArrayOf(0, (serial+1).toByte(), 4, 0, 0, 0)).encode()
        assertFalse(engine.isExpectedResponse(unrelated))
        assertEquals(ProtocolEvent.Ignored, engine.receive(unrelated, 12_500).events.single())
        engine.outboundAcknowledged(19_900)
        engine.tick(19_999)
        reject { engine.tick(20_000) }
        assertEquals(EngineState.FAILED, engine.state)
    }

    @Test fun controlResultRequiresUniqueStatusAndCorrectAction() {
        assertEquals(1 to 0, PostAuth.parseResult(hexBytes("4203e00101"), 0x42))
        assertEquals(0 to 3, PostAuth.parseResult(hexBytes("4206e00100e10103"), 0x42))
        for (raw in listOf("4303e00101","4203e001","4206e00101e00100","4203e10101")) {
            reject { PostAuth.parseResult(hexBytes(raw), 0x42) }
        }
    }

    @Test fun unverifiedReceiptCannotSucceed() {
        val engine = verifiedFixture()
        val request = engine.sendControlAwaitReceipt(hexBytes("4203010100"), 5)
        val serial = Frame.decode(request.outbound.single()).serial
        val packet = Frame(0x90, 0xa1, 8, byteArrayOf(0, serial.toByte(), 4, 0, 0, 0) + ByteArray(32)).encode()
        assertTrue(engine.isExpectedResponse(packet))
        reject { engine.receive(packet, 6) }
        assertEquals(EngineState.FAILED, engine.state)
    }

    @Test fun timeoutAndExplicitLoginFields() {
        val engine=ProtocolEngine(target(),SessionMaterial(ByteArray(16),byteArrayOf(1)),helloTimeoutMillis=4)
        engine.start(0)
        engine.outboundAcknowledged(0)
        reject {
            engine.tick(4)
        }
        assertEquals(EngineState.FAILED,engine.state)
        reject {
            PostAuth.loginV1("13800000000",1,1,byteArrayOf(),byteArrayOf(),byteArrayOf(),byteArrayOf(1))
        }
    }
    @Test fun statusMACOnlyIndependentCounterAndBoundedDedup() {
        val key=ByteArray(16){
            0x42
        }
        val seed=ByteArray(16)
        val cipher=SessionCipher(key,seed)
        val receiver=StatusReceiver(cipher,seed)
        fun envelope(counter:ByteArray,plain:ByteArray):ByteArray {
            val padded=(plain+byteArrayOf(0x80.toByte())).let {
                it.copyOf(((it.size+15)/16)*16)
            }
            val encrypted=Crypto.aesCBC(key,padded,Crypto.aesCBC(key,counter))
            return encrypted+Crypto.cmac(key,counter+encrypted)
        }
        val packet=envelope(seed,byteArrayOf(0x10,1))
        val opened=receiver.open(packet)!!
        assertEquals(0,opened.counterOffset)
        assertTrue(opened.freshnessUnknown)
        assertNull(receiver.open(packet))
        assertNotNull(receiver.open(envelope(seed,byteArrayOf(0x10,2)))) // peer fixed counter compatibility
        assertNull(receiver.open(packet.copyOf().also {
            it[0]=(it[0].u() xor 1).toByte()
        }))
        val outside=seed.copyOf().also {
            it[15]=9
        }
        assertNull(receiver.open(envelope(outside,byteArrayOf(1))))
        assertArrayEquals(seed,cipher.transmitCounter)
    }
    @Test fun capabilityCannotBeAdvancedByUnrelatedAck() {
        val engine=ProtocolEngine(target(),SessionMaterial(ByteArray(16),byteArrayOf(1)))
        engine.start(0)
        reject {
            engine.receive(Frame(0x90,0xa1,1,hexBytes("000104fb0000")).encode(),1)
        }
        assertEquals(EngineState.FAILED,engine.state)
    }
    @Test fun authenticatedWrongActionIsRejected() {
        val c=SessionCipher(ByteArray(16){
            1
        },ByteArray(16))
        val sealed=c.seal(hexBytes("540003"))
        val tx=PostAuthTransaction(PostAuthKind.ACCOUNT_IDENTITY,1,c,c.transmitCounter)
        reject {
            tx.receive(AssembledResponse(0x90,2,listOf(ResponsePrefix(hexBytes("000104fb0000"))),sealed))
        }
    }

    @Test fun defaultMTUCapabilityAndDestroyedMaterials() {
        val material=SessionMaterial(ByteArray(16){7},byteArrayOf(1))
        val engine=ProtocolEngine(target(),material)
        val frames=engine.start(0).outbound
        assertEquals(2,frames.size)
        assertTrue(frames.all { it.size <= 20 })
        engine.cancel()
        material.destroy()
        assertTrue(material.rootKey.all { it==0.toByte() })
        assertTrue(material.authorizationPayload.all { it==0.toByte() })
        reject { ProtocolEngine(target(),material) }
    }

    @Test fun responseDeadlineStartsAfterWholeMTU23WriteBatchDrains() {
        val engine = ProtocolEngine(target(), SessionMaterial(ByteArray(16), ByteArray(196)), mtu = 23)
        engine.start(0)
        engine.outboundAcknowledged(0)
        val auth = engine.receive(Frame(0x90, 0xa1, 10, hexBytes("0000fffb0000")).encode(), 1)
        assertEquals(14, auth.outbound.size)
        auth.outbound.forEachIndexed { index, frame ->
            assertTrue(frame.size <= 20)
            engine.tick(1L + (index + 1) * 500L)
        }
        // Seven seconds elapsed writing: the six-second response timer is still unarmed.
        assertEquals(EngineState.AUTHENTICATION, engine.state)
        engine.outboundAcknowledged(7001)
        engine.tick(13000)
        // A redundant queue-idle callback must not push the deadline back.
        engine.outboundAcknowledged(13000)
        reject { engine.tick(13001) }
        assertEquals(EngineState.FAILED, engine.state)
    }

    @Test fun capabilityDeadlineAlsoWaitsForWritesAndUsesOwnTimeout() {
        val engine = ProtocolEngine(target(), SessionMaterial(ByteArray(16), byteArrayOf(1)),
            helloTimeoutMillis = 4, authenticationTimeoutMillis = 9)
        engine.start(0)
        engine.tick(100)
        engine.outboundAcknowledged(100)
        engine.tick(103)
        reject { engine.tick(104) }
    }

    @Test fun expectedResponseRoutingIsStructuralBoundedAndSideEffectFree() {
        val engine = ProtocolEngine(target(), SessionMaterial(ByteArray(16), byteArrayOf(1)), helloTimeoutMillis = 4)
        engine.start(0)
        engine.outboundAcknowledged(0)
        assertTrue(engine.isExpectedResponse(Frame(0x90,0xa1,99,hexBytes("0000fffb0000")).encode()))
        // Merely checking candidates cannot move/extend the response timer.
        assertEquals(EngineState.CAPABILITY, engine.state)
        assertFalse(engine.isExpectedResponse(byteArrayOf(0x90.toByte(),1,2,3,4,5,6,7,8,9,10,11)))
        assertFalse(engine.isExpectedResponse(Frame(0x90,0xa1,9,hexBytes("0001fffb0000")).encode()))
        assertFalse(engine.isExpectedResponse(Frame(0x90,0xa1,9,hexBytes("000004fb0000")).encode()))
        assertFalse(engine.isExpectedResponse(Frame(0x90,0xa1,9,hexBytes("0000fffb0000"),9).encode()))
        assertFalse(engine.isExpectedResponse(Frame(0x90,0xf1,9,hexBytes("0000fffb0000"),9).encode()))
        assertTrue(engine.isExpectedResponse(Frame(0x90,0xf2,9,hexBytes("0000fffb0000")+ByteArray(8),32).encode()))
        assertTrue(engine.isExpectedResponse(Frame(0x64,1,9,hexBytes("0000fffb0000")+ByteArray(8),14).encode()))
        assertFalse(engine.isExpectedResponse(Frame(0x64,0xf2,9,hexBytes("0000fffb0000"),65535).encode()))
        assertFalse(engine.isExpectedResponse(ByteArray(3001)))
        reject { engine.tick(4) }
    }
}
