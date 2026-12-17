import XCTest
import CryptoKit
import Security
@testable import CheryBLEKeySDK

private final class ProvisioningIdentityMemory: IngeekTargetDeviceIdentity.Storage {
    var data: Data?, key: SecKey?
    func recordData() throws -> Data? { data }
    func wrappingPrivateKey() throws -> SecKey? { key }
    func createWrappingPrivateKey() throws -> SecKey {
        let attrs: [String:Any] = [kSecAttrKeyType as String:kSecAttrKeyTypeRSA,kSecAttrKeySizeInBits as String:2048,kSecAttrIsPermanent as String:false]
        var error: Unmanaged<CFError>?
        let created = try XCTUnwrap(SecKeyCreateRandomKey(attrs as CFDictionary,&error))
        key = created; return created
    }
    func insertRecord(_ data: Data) throws { self.data = data }
}
private final class ProvisioningMaterialMemory: IngeekProvisioningMaterialStore {
    var value: IngeekAuthorizedKeyImport?
    func load() throws -> IngeekAuthorizedKeyImport? { value }
    func save(_ credential: IngeekAuthorizedKeyImport, identity: IngeekTargetDeviceIdentity) throws -> IngeekAuthorizedKeyImport.Receipt {
        let receipt = try credential.verify(using:identity); value = credential; return receipt
    }
}
private actor ProvisioningHTTPFake: IngeekProvisioningTransport {
    var responses: [IngeekProvisioningHTTPResponse]
    var headers: [[String:String]] = [], bodies: [Data] = []
    init(_ responses: [IngeekProvisioningHTTPResponse]) { self.responses = responses }
    func request(url: URL, headers: [String:String], body: Data, timeout: TimeInterval) async throws -> IngeekProvisioningHTTPResponse {
        self.headers.append(headers); bodies.append(body)
        guard !responses.isEmpty else { throw IngeekProvisioningError.transport }
        return responses.removeFirst()
    }
    func count() -> Int { bodies.count }
    func append(_ response: IngeekProvisioningHTTPResponse) { responses.append(response) }
    func requestAt(_ index: Int) -> ([String:String],Data) { (headers[index],bodies[index]) }
}
private actor ProvisioningJournal {
    var records: [IngeekProvisioningSession] = []
    func save(_ value: IngeekProvisioningSession) { records.append(value) }
    func all() -> [IngeekProvisioningSession] { records }
}

final class IngeekProvisioningTests: XCTestCase {
    let vin = "LAAAAAAAAAAAAAAAA", otherVIN = "LVVTEST0000000002"
    let phone = "00000000000", userID = "synthetic-user"
    let key = Data((0..<16).map(UInt8.init))
    func encode(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.withoutEscapingSlashes]) }
    func config(model: String = "AndroidCompatPhone") throws -> IngeekProvisioningConfiguration {
        try .init(endpoint:URL(string:"https://example.invalid/cheryAppData/DKtrans/business")!,appID:"synthetic-app",transportKey:key,applicationFingerprint:String(repeating:"A",count:40),model:model)
    }
    func credentials(phone: String = "00000000000", token: String = "synthetic-sdk-token") throws -> IngeekProvisioningCredentials {
        try .init(phone:phone,dtspUserID:userID,sdkToken:token)
    }
    private func identity() throws -> (IngeekTargetDeviceIdentity,ProvisioningIdentityMemory) {
        let memory = ProvisioningIdentityMemory()
        return (try .loadOrCreate(backend:.recoveredAndroidSoftwareClassic,storage:memory),memory)
    }
    func response(_ payload: [String:Any]? = nil, authorization: String? = nil, code: Int = 0) throws -> IngeekProvisioningHTTPResponse {
        var envelope: [String:Any] = ["code":code]
        if let payload {
            envelope["data"] = ["resData":try IngeekRequestParameterCipher(fixedAPKTransportKey:key).encryptUTF8(encode(payload))]
        }
        return .init(status:200,headers:authorization.map {["Authorization":$0]} ?? [:],body:try encode(envelope))
    }
    private func requestParameters(_ transport: ProvisioningHTTPFake, _ index: Int) async throws -> ([String:String],[String:Any],[String:Any]) {
        let (headers,body) = await transport.requestAt(index)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with:body) as? [String:Any])
        let clear = try IngeekRequestParameterCipher(fixedAPKTransportKey:key).decryptUTF8(XCTUnwrap(envelope["parameters"] as? String))
        return (headers,envelope,try XCTUnwrap(JSONSerialization.jsonObject(with:clear) as? [String:Any]))
    }
    func testInitializationAndStatusExactWireAndWriteAhead() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([try response(authorization:"synthetic-auth-1"),try response(["status":2,"keyId":"synthetic-key"],authorization:"synthetic-auth-2")])
        let journal = ProvisioningJournal()
        let client = try IngeekProvisioningClient(configuration:config(),transport:http,persistSession:{ await journal.save($0) })
        let initialized = try await client.initialize(for:identity,credentials:credentials())
        XCTAssertEqual(initialized.stage,"ready")
        let (h,b,p) = try await requestParameters(http,0)
        XCTAssertEqual(b["operation"] as? String,"00")
        XCTAssertEqual((b["publicData"] as? [String:String])?["userid"],userID)
        XCTAssertNil(h["Authorization"]); XCTAssertNil(h["accessSessionId"])
        XCTAssertEqual(h["App-Token"],"synthetic-sdk-token")
        XCTAssertEqual(h["Cookie"],"userid=synthetic-user; usersig=synthetic-sdk-token")
        XCTAssertEqual(p["deviceId"] as? String,identity.record.deviceID)
        XCTAssertEqual(p["teeUUID"] as? String,try identity.publicKeySPKI().base64EncodedString())
        XCTAssertEqual(p["sign"] as? String,String(repeating:"A",count:40))
        XCTAssertEqual(p["system"] as? String,"13")
        XCTAssertEqual(p["model"] as? String,"AndroidCompatPhone")
        let status = try await client.keyStatus(vin:vin)
        XCTAssertEqual(status.keyStatus,2); XCTAssertTrue(status.allowsDownload)
        let (h2,b2,p2) = try await requestParameters(http,1)
        XCTAssertEqual(h2["Authorization"],"synthetic-auth-1")
        XCTAssertEqual(b2["operation"] as? String,"35"); XCTAssertNil(b2["publicData"])
        XCTAssertEqual(p2 as? [String:String],["vin":vin])
        let records = await journal.all()
        XCTAssertEqual(records.first?.stage,"initializing")
        XCTAssertEqual(records.first?.authorization,"")
        XCTAssertEqual(records.last?.authorization,"synthetic-auth-2")
        XCTAssertFalse(String(describing:records.last!).contains("synthetic-auth"))
    }
    /// 35/31 复用初始化时留存的令牌，因此必须能就地轮换；账号或目标身份变化则必须拒绝。
    func testCredentialRotationKeepsBindingAndRejectsDifferentAccount() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([try response(authorization:"synthetic-auth-1"),
                                         try response(["status":1,"keyId":"synthetic-key"],authorization:"synthetic-auth-1")])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials())
        // 换手机号属于另一个账号，绑定不一致必须拒绝且不改变后续请求用的令牌。
        var rejected = false
        do { try await client.updateCredentials(credentials(phone:"11111111111",token:"other-token")) }
        catch IngeekProvisioningError.bindingMismatch { rejected = true }
        XCTAssertTrue(rejected)
        try await client.updateCredentials(credentials(token:"rotated-token"))
        _ = try await client.keyStatus(vin:vin)
        let (headers,_) = await http.requestAt(1)
        XCTAssertEqual(headers["App-Token"],"rotated-token")
        XCTAssertEqual(headers["Authorization"],"synthetic-auth-1")
    }
    func testInitializationTimeoutCannotRepeatEvenAfterRestore() async throws {
        let (identity,_) = try identity(); let http = ProvisioningHTTPFake([])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        do { _ = try await client.initialize(for:identity,credentials:credentials()); XCTFail() } catch {}
        let status = await client.status(); XCTAssertEqual(status.stage,"uncertain")
        do { _ = try await client.initialize(for:identity,credentials:credentials()); XCTFail() } catch IngeekProvisioningError.alreadyAttempted {}
        let exported = await client.exportSession()
        let saved = try XCTUnwrap(exported)
        let restored = try IngeekProvisioningClient(configuration:config(),transport:http,session:saved,credentials:credentials(token:"new-synthetic-sdk-token"))
        do { _ = try await restored.initialize(for:identity,credentials:credentials()); XCTFail() } catch IngeekProvisioningError.alreadyAttempted {}
        let count = await http.count(); XCTAssertEqual(count,1)
    }
    func testHeaderRotationBeforeBusinessAndMalformedBodyAndBindingRestore() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([try response(authorization:"auth-one"),try response(authorization:"auth-two",code:7),.init(status:200,headers:["authorization":"auth-three"],body:Data("not-json".utf8))])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials())
        do { _ = try await client.keyStatus(vin:vin); XCTFail() } catch IngeekProvisioningError.business(7) {}
        let authTwo = await client.exportSession()?.authorization
        XCTAssertEqual(authTwo,"auth-two")
        do { _ = try await client.keyStatus(vin:vin); XCTFail() } catch IngeekProvisioningError.malformedResponse {}
        let exported = await client.exportSession()
        let saved = try XCTUnwrap(exported)
        XCTAssertEqual(saved.authorization,"auth-three")
        XCTAssertThrowsError(try IngeekProvisioningClient(configuration:config(model:"other-model"),transport:http,session:saved,credentials:credentials()))
        XCTAssertThrowsError(try IngeekProvisioningClient(configuration:config(),transport:http,session:saved,credentials:credentials(phone:"11111111111")))
    }
    func testHeaderInjectionAndOversizeRejectedWithoutLosingOldToken() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([try response(authorization:"auth-one"),.init(status:200,headers:["Authorization":"bad\r\nheader"],body:Data("{}".utf8)),.init(status:200,headers:["Authorization":"auth-two"],body:Data(),bodyExceededLimit:true)])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials())
        do { _ = try await client.keyStatus(vin:vin); XCTFail() } catch IngeekProvisioningError.malformedResponse {}
        let authOne = await client.exportSession()?.authorization
        XCTAssertEqual(authOne,"auth-one")
        do { _ = try await client.keyStatus(vin:vin); XCTFail() } catch IngeekProvisioningError.responseTooLarge {}
        let authTwo = await client.exportSession()?.authorization
        XCTAssertEqual(authTwo,"auth-two")
        XCTAssertThrowsError(try credentials(token:"bad\nheader"))
    }
    func testDownloadRequiresFreshSelectedVINStatusAndBlocksUnknownState() async throws {
        let (identity,_) = try identity(); let store = ProvisioningMaterialMemory()
        let http = ProvisioningHTTPFake([try response(authorization:"auth"),try response(["status":2]),try response(["status":99])])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials())
        do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:store); XCTFail() } catch IngeekProvisioningError.staleStatus {}
        _ = try await client.keyStatus(vin:vin)
        do { _ = try await client.downloadAndSave(vin:otherVIN,identity:identity,store:store); XCTFail() } catch IngeekProvisioningError.staleStatus {}
        let status = try await client.keyStatus(vin:vin); XCTAssertFalse(status.allowsDownload)
        do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:store); XCTFail() } catch IngeekProvisioningError.downloadNotAllowed {}
        let count = await http.count(); XCTAssertEqual(count,3)
    }
    func testDownloadServerBindingMismatchIsUncertainAndNeverSavedOrRetried() async throws {
        let (identity,_) = try identity(); let store = ProvisioningMaterialMemory()
        let http = ProvisioningHTTPFake([try response(authorization:"auth"),try response(["status":1]),try response(["vin":otherVIN,"userid":userID],authorization:"new-auth")])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials()); _ = try await client.keyStatus(vin:vin)
        do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:store); XCTFail() } catch IngeekProvisioningError.bindingMismatch {}
        XCTAssertNil(store.value)
        let status = await client.status(); XCTAssertEqual(status.stage,"uncertain")
        let attempt = await client.exportSession()?.downloadAttempts[vin]
        XCTAssertEqual(attempt,"uncertain")
        do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:store); XCTFail() } catch {}
        let count = await http.count(); XCTAssertEqual(count,3)
    }
    func testDownloadAuthenticatesOwnTargetAndSavesEncryptedCarrierOnly() async throws {
        let (identity,memory) = try identity(); let store = ProvisioningMaterialMemory()
        let payload = try downloadPayload(publicKey:XCTUnwrap(SecKeyCopyPublicKey(XCTUnwrap(memory.key))))
        let http = ProvisioningHTTPFake([try response(authorization:"auth"),try response(["status":2,"keyId":"synthetic-key"]),try response(payload)])
        let journal = ProvisioningJournal()
        let client = try IngeekProvisioningClient(configuration:config(),transport:http,persistSession:{ await journal.save($0) })
        _ = try await client.initialize(for:identity,credentials:credentials()); _ = try await client.keyStatus(vin:vin)
        let receipt = try await client.downloadAndSave(vin:vin,identity:identity,store:store)
        XCTAssertEqual(receipt.keyBits,128); XCTAssertEqual(receipt.vinSuffix,String(vin.suffix(4)))
        XCTAssertEqual(receipt.identityFingerprint,try identity.publicKeyFingerprint())
        let (_,b,p) = try await requestParameters(http,2)
        XCTAssertEqual(b["operation"] as? String,"31"); XCTAssertNil(b["publicData"])
        XCTAssertEqual(p["vin"] as? String,vin); XCTAssertEqual(p["deviceId"] as? String,identity.record.deviceID)
        XCTAssertNotNil(store.value)
        let records = await journal.all()
        XCTAssertTrue(records.contains(where:{$0.downloadAttempts[vin] == "attempting"}))
        XCTAssertEqual(records.last?.downloadAttempts[vin],"saved")
        do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:store); XCTFail() } catch IngeekProvisioningError.existingMaterial {}
        let count = await http.count(); XCTAssertEqual(count,3)
    }
    func testBodyStreamFailureStillRotatesAuthorizationAndHTTP500IsUncertain() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([try response(authorization:"auth-one"),
            .init(status:200,headers:["Authorization":"auth-two"],body:Data(),bodyReadFailed:true)])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials())
        do { _ = try await client.keyStatus(vin:vin); XCTFail() } catch IngeekProvisioningError.transport {}
        let rotated = await client.exportSession()?.authorization; XCTAssertEqual(rotated,"auth-two")
        let serverFailure = ProvisioningHTTPFake([.init(status:500,headers:[:],body:Data())])
        let failed = try IngeekProvisioningClient(configuration:config(),transport:serverFailure)
        do { _ = try await failed.initialize(for:identity,credentials:credentials()); XCTFail() } catch IngeekProvisioningError.http(500) {}
        let status = await failed.status(); XCTAssertEqual(status.stage,"uncertain")
    }
    func testStatusSnapshotExpiresBeforeCallerConsumesDownloadJournal() async throws {
        let (identity,_) = try identity()
        let config = try IngeekProvisioningConfiguration(endpoint:URL(string:"https://example.invalid/business")!,
            appID:"synthetic-app",transportKey:key,applicationFingerprint:String(repeating:"A",count:40),statusFreshness:0.001)
        let http = ProvisioningHTTPFake([try response(authorization:"auth"),try response(["status":2])])
        let client = try IngeekProvisioningClient(configuration:config,transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials()); _ = try await client.keyStatus(vin:vin)
        try await Task.sleep(nanoseconds:5_000_000)
        let snapshot = await client.status()
        XCTAssertEqual(snapshot.stage,"statusRead"); XCTAssertEqual(snapshot.keyStatus,2); XCTAssertFalse(snapshot.allowsDownload)
        do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:ProvisioningMaterialMemory()); XCTFail() } catch IngeekProvisioningError.staleStatus {}
        let attempt = await client.exportSession()?.downloadAttempts[vin]; XCTAssertNil(attempt)
        let count = await http.count(); XCTAssertEqual(count,2)
    }
    func testJournalFailureBeforeMutationCannotSendHTTPRequest() async throws {
        let (identity,_) = try identity(); let http = ProvisioningHTTPFake([])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http,persistSession:{ _ in throw IngeekProvisioningError.storage })
        do { _ = try await client.initialize(for:identity,credentials:credentials()); XCTFail() } catch IngeekProvisioningError.storage {}
        let count = await http.count(); XCTAssertEqual(count,0)
        let status = await client.status(); XCTAssertEqual(status.stage,"uncertain")
    }
    func testDownloadedUserAndRecipientMustMatchBeforeSave() async throws {
        let (identity,memory) = try identity(); let (otherIdentity,otherMemory) = try self.identity()
        for useWrongUser in [true,false] {
            var payload = try downloadPayload(publicKey:XCTUnwrap(SecKeyCopyPublicKey(XCTUnwrap((useWrongUser ? memory : otherMemory).key))))
            if useWrongUser { payload["userid"] = "other-synthetic-user" }
            let http = ProvisioningHTTPFake([try response(authorization:"auth"),try response(["status":1]),try response(payload)])
            let client = try IngeekProvisioningClient(configuration:config(),transport:http)
            _ = try await client.initialize(for:identity,credentials:credentials()); _ = try await client.keyStatus(vin:vin)
            let store = ProvisioningMaterialMemory()
            do { _ = try await client.downloadAndSave(vin:vin,identity:identity,store:store); XCTFail() } catch {}
            XCTAssertNil(store.value)
            let status = await client.status(); XCTAssertEqual(status.stage,"uncertain")
        }
        _ = otherIdentity
    }
    /// Operation 37 is a read-only identifier query: exact wire format, no stage change.
    func testVehicleInfoOperation37ReadsIdentifierWithoutTouchingStage() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([
            try response(authorization:"synthetic-auth-1"),
            try response(["vin":vin,"bleId":"f1c2a5d21287","bleMac":"F1:C2:A5:D2:12:87",
                          "bleSn":"SN-1","factoryNo":"F-1","keyFactor":"synthetic-factor"])])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        _ = try await client.initialize(for:identity,credentials:credentials())
        let record = try await client.vehicleInfo(vin:vin)
        XCTAssertEqual(record.vin,vin)
        XCTAssertEqual(record.bleMAC,"F1C2A5D21287")
        XCTAssertEqual(record.bleIdentifier,"F1C2A5D21287")
        XCTAssertEqual(record.serial,"SN-1")
        XCTAssertEqual(record.factoryNumber,"F-1")
        XCTAssertTrue(record.hasKeyFactor)
        XCTAssertFalse(record.description.contains("F1C2A5D21287"))
        let (headers,envelope,parameters) = try await requestParameters(http,1)
        XCTAssertEqual(envelope["operation"] as? String,"37")
        XCTAssertNil(envelope["publicData"])
        XCTAssertEqual(parameters.count,1)
        XCTAssertEqual(parameters["vin"] as? String,vin)
        XCTAssertEqual(headers["Authorization"],"synthetic-auth-1")
        XCTAssertEqual(headers["AppId"],"synthetic-app")
        let status = await client.status()
        XCTAssertEqual(status.stage,"ready")
    }

    func testVehicleInfoRequiresSessionAndRejectsForeignVIN() async throws {
        let (identity,_) = try identity()
        let http = ProvisioningHTTPFake([try response(authorization:"synthetic-auth-1"),
            try response(["vin":otherVIN,"bleMac":"F1:C2:A5:D2:12:87"])])
        let client = try IngeekProvisioningClient(configuration:config(),transport:http)
        do { _ = try await client.vehicleInfo(vin:vin); XCTFail("must require operation 00") }
        catch let error as IngeekProvisioningError {
            if case .notInitialized = error {} else { XCTFail("unexpected \(error)") }
        }
        _ = try await client.initialize(for:identity,credentials:credentials())
        do { _ = try await client.vehicleInfo(vin:vin); XCTFail("must reject another vehicle") }
        catch let error as IngeekProvisioningError {
            if case .bindingMismatch = error {} else { XCTFail("unexpected \(error)") }
        }
    }

    private func der(_ tag: UInt8, _ data: Data) -> Data {
        let size = data.count
        let length = size < 128 ? Data([UInt8(size)]) : size < 256 ? Data([0x81,UInt8(size)]) : Data([0x82,UInt8(size >> 8),UInt8(size & 255)])
        return Data([tag]) + length + data
    }
    private func downloadPayload(publicKey: SecKey) throws -> [String:Any] {
        // Disposable synthetic material addressed to the test's ephemeral RSA key, no Keychain use.
        let transport = Data((32..<64).map(UInt8.init)), root = Data((0..<16).map(UInt8.init))
        var error: Unmanaged<CFError>?
        let encrypted = try XCTUnwrap(SecKeyCreateEncryptedData(publicKey,.rsaEncryptionOAEPSHA1,transport as CFData,&error)) as Data
        let nonce = Data((0..<12).map(UInt8.init))
        let description = der(0x30,der(0x02,Data([3])) + der(0x30,Data([0x05,0])))
        let box = try AES.GCM.seal(root,using:SymmetricKey(data:transport),nonce:AES.GCM.Nonce(data:nonce),authenticating:description)
        let envelope = der(0x30,der(0x02,Data([0])) + der(0x04,encrypted) + der(0x04,nonce) + description + der(0x04,box.ciphertext) + der(0x04,box.tag))
        var header = Data(repeating:0,count:15); header[10] = 0; header[11] = 128; header[12] = 1
        header[13] = UInt8(envelope.count >> 8); header[14] = UInt8(envelope.count & 255)
        var info = Data(repeating:0,count:147); info.replaceSubrange(119..<130,with:phone.utf8)
        func hex(_ data: Data) -> String { data.map {String(format:"%02x",$0)}.joined() }
        return ["vin":vin,"userid":userID,"keyId":"synthetic-key","vckInfo":hex(info),"df":"010203","encKey":hex(header+envelope)]
    }
}
