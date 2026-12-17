#if BLUETOOTH_KEYS_ENABLED && !DIST_BUILD
import Foundation
import ObjectiveC

/// 借 SDK 之手发一次控车指令，只为了**抓一帧真实的上行密文**。
///
/// 为什么要走这条路：自研通道已经能把会话建起来，但要给 ESP32 用，缺的是
/// 「解锁指令的明文长什么样」。这个东西没法猜——猜错一位车端就不认。
/// 而 SDK 手里有完整的状态机，让它发一次，BLETrafficTap 把 FFF1 的写入抓下来，
/// 回来用会话密钥一解，明文和帧格式就都有了。
///
/// 注意：这里只构造指令对象、调用 `sendVehicleCommand:success:failure:`，
/// 不做任何加密——加密在 SDK 内部，抓到的是它加完的结果。
@MainActor
final class SDKCommandProbe: ObservableObject {

    static let shared = SDKCommandProbe()

    @Published private(set) var lines: [String] = []
    @Published private(set) var busy = false

    private var hooksInstalled = false

    // MARK: 日志

    private func note(_ text: String) {
        lines.append(text)
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        IngeekVendorBridge.appendTrace("[指令] \(text)")
    }

    func clear() { lines = [] }

    // MARK: 挂钩

    /// 记录 SDK **自己**发指令时的对象字段。
    ///
    /// 目前我们手动构造指令，理论上用不上；但 SDK 在连接后会自己跑
    /// 个性化 / 校准 / 登录同步，其中可能夹带指令帧。挂上这两个一参数入口，
    /// 就能在日志里看清「哪些帧是 SDK 主动发的、参数是什么」。
    func installHooks() {
        guard !hooksInstalled else { return }
        guard let cls = NSClassFromString("IngeekDigitalKeyKit") else { return }
        hooksInstalled = true
        var hooked: [String] = []
        for name in ["sendVehicleCommand:", "sendVehicleCommandEx:", "sendVehicleCommand:success:failure:"] {
            let sel = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(cls, sel) else { continue }
            let original = method_getImplementation(method)
            typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { receiver, command in
                if let command = command as? NSObject {
                    let text = Self.describe(command)
                    IngeekVendorBridge.appendTrace("[指令] SDK 自发 \(name) \(text)")
                }
                unsafeBitCast(original, to: Fn.self)(receiver, sel, command)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
            hooked.append(name)
        }
        IngeekVendorBridge.appendTrace("· 已挂钩 \(hooked.isEmpty ? "（一个都没找到）" : hooked.joined(separator: " / "))")
    }

    // MARK: 发送

    /// - Parameters:
    ///   - code: `IngeekVehicleCommand.command`，int64，SDK 里叫「指令枚举」。
    ///   - tag: 同上对象的 `tag`，uint8。空则用 SDK 的默认值。
    ///   - value: 直接塞进 `value` 的原始字节。空则不给，让 SDK 自己按枚举取配置值。
    func send(code: Int64, tag: UInt8?, value: Data?, vin: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        installHooks()
        // 点这个按钮就是为了抓 FFF1 的上行密文。抓包钩子默认关（日常用钥匙要零侵入），
        // 这里按用途强行打开——它是纯旁路，只读不改，装上不影响 SDK 行为。
        BLETrafficTap.install()

        guard let kit = Self.resolveKit() else {
            note("✗ 拿不到 IngeekDigitalKeyKit 单例")
            return
        }
        note("· 单例 \(Self.describeObject(kit))")

        guard let command = makeCommand(code: code, tag: tag, value: value, vin: vin) else {
            note("✗ 构造 IngeekVehicleCommand 失败")
            return
        }
        note("· 指令对象 \(Self.describe(command))")

        // 不再用 responds(to:) 当门禁：这本 SDK 重写了 respondsToSelector 做混淆白名单，
        // 明明 216 个方法里就有 sendVehicleCommand:success:failure:，它照样回 false。
        // 直接看方法表，有实现就调。
        var receiver: NSObject = kit
        var sel = NSSelectorFromString("sendVehicleCommand:success:failure:")
        var twoBlocks = class_getInstanceMethod(type(of: kit), sel) != nil

        if !twoBlocks {
            let alt = NSSelectorFromString("sendVehicleCommandEx:")
            if class_getInstanceMethod(type(of: kit), alt) != nil {
                sel = alt
                twoBlocks = false
                note("· 改用 sendVehicleCommandEx:（单参数，无回调）")
            } else {
                note("✗ \(NSStringFromClass(type(of: kit))) 的方法表里没有 sendVehicleCommand 系列")
                note("· 该类含 send 的方法：\(Self.methods(matching: "send", on: type(of: kit)))")
                if let owner = Self.findClassDefining(NSSelectorFromString("sendVehicleCommand:success:failure:")),
                   let instance = Self.instance(of: owner) {
                    receiver = instance
                    sel = NSSelectorFromString("sendVehicleCommand:success:failure:")
                    twoBlocks = true
                    note("· 改用 \(NSStringFromClass(owner)) 的实例发送")
                } else {
                    note("✗ 全进程都找不到 sendVehicleCommand:success:failure: 的实现")
                    return
                }
            }
        }

        if !twoBlocks {
            let ok = Self.callOne(receiver, sel, arg: command)
            note(ok ? "· 已用单参数接口发出（无回调）" : "✗ 单参数接口调用失败")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return
        }

        let box = CallbackBox()
        let started = Date()
        let sent = Self.callTwoBlocks(
            receiver, NSStringFromSelector(sel), arg: command,
            success: { ptr in
                box.record("✓ 成功回调：\(IngeekVendorBridge.shortPointer(ptr))")
            },
            failure: { ptr in
                box.record("✗ 失败回调：\(IngeekVendorBridge.shortPointer(ptr))")
            })
        guard sent else {
            note("✗ 调用没发出去（方法签名不匹配）")
            return
        }
        note("· 已发起，等回调（最多 12 秒）")

        for _ in 0..<120 where !box.done {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if box.done {
            note("\(box.text)（\(ms)ms）")
        } else {
            note("· 12 秒没有回调。SDK 可能把指令丢了——看上面的「指令对象」和导出日志里的 FFF1")
        }
    }

    private final class CallbackBox {
        private let lock = NSLock()
        private var _text = ""
        private var _done = false
        var text: String { lock.lock(); defer { lock.unlock() }; return _text }
        var done: Bool { lock.lock(); defer { lock.unlock() }; return _done }
        func record(_ value: String) {
            lock.lock(); defer { lock.unlock() }
            _text = value; _done = true
        }
    }

    // MARK: 构造指令对象

    private func makeCommand(code: Int64, tag: UInt8?, value: Data?, vin: String) -> NSObject? {
        guard let cls = NSClassFromString("IngeekVehicleCommand") else { return nil }

        let allocSel = NSSelectorFromString("alloc")
        guard let allocMethod = class_getClassMethod(cls, allocSel) else { return nil }
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> AnyObject?
        guard let raw = unsafeBitCast(method_getImplementation(allocMethod),
                                      to: AllocFn.self)(cls, allocSel) else { return nil }

        let initSel = NSSelectorFromString("initWithCommand:")
        guard let initMethod = class_getInstanceMethod(cls, initSel) else { return nil }
        typealias InitFn = @convention(c) (AnyObject, Selector, Int64) -> AnyObject?
        guard let made = unsafeBitCast(method_getImplementation(initMethod),
                                       to: InitFn.self)(raw, initSel, code) as? NSObject else { return nil }

        if !vin.isEmpty, made.responds(to: NSSelectorFromString("setVin:")) {
            Self.callVoid(made, "setVin:", vin as NSString)
        }
        if let tag, made.responds(to: NSSelectorFromString("setTag_:")) {
            let sel = NSSelectorFromString("setTag_:")
            if let method = class_getInstanceMethod(type(of: made), sel) {
                typealias Fn = @convention(c) (AnyObject, Selector, UInt8) -> Void
                unsafeBitCast(method_getImplementation(method), to: Fn.self)(made, sel, tag)
            }
        }
        if let value, !value.isEmpty, made.responds(to: NSSelectorFromString("appendData:")) {
            Self.callVoid(made, "appendData:", value as NSData)
        }
        return made
    }

    /// 把一个 `IngeekVehicleCommand` 的字段读成人话。只读 KVC，不改任何状态。
    static func describe(_ command: NSObject) -> String {
        var parts: [String] = [NSStringFromClass(type(of: command))]
        if command.responds(to: NSSelectorFromString("command")) {
            parts.append("command=\(Self.readInt64(command, "command") ?? -1)")
        }
        if command.responds(to: NSSelectorFromString("tag")) {
            parts.append("tag=\(Self.readInt64(command, "tag") ?? -1)")
        }
        if let value = Self.readObject(command, "value") as? NSData {
            parts.append("value=\(value.length)B \((value as Data).dkHex)")
        }
        if let vin = Self.readObject(command, "vin") as? NSString {
            parts.append("vin=***\((vin as String).suffix(4))")
        }
        return parts.joined(separator: " ")
    }

    // MARK: 运行时小工具

    /// 取 SDK 网关单例。`sharedInstance` 的类型编码是 `@16@0:8`（返回 id），
    /// 但个别混淆版本会返回类对象本身，那样所有实例方法都"不响应"——这里挡掉。
    private static func resolveKit() -> NSObject? {
        guard let cls = NSClassFromString("IngeekDigitalKeyKit") else { return nil }
        let sel = NSSelectorFromString("sharedInstance")
        if let method = class_getClassMethod(cls, sel) {
            typealias Fn0 = @convention(c) (AnyClass, Selector) -> AnyObject?
            if let obj = unsafeBitCast(method_getImplementation(method), to: Fn0.self)(cls, sel) as? NSObject,
               !Self.isClassObject(obj) {
                return obj
            }
        }
        // 没单例（或拿到的是类对象）：自己 alloc/init 一个。
        let allocSel = NSSelectorFromString("alloc")
        guard let allocMethod = class_getClassMethod(cls, allocSel) else { return nil }
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> AnyObject?
        guard let raw = unsafeBitCast(method_getImplementation(allocMethod),
                                      to: AllocFn.self)(cls, allocSel) else { return nil }
        let initSel = NSSelectorFromString("init")
        guard let initMethod = class_getInstanceMethod(cls, initSel) else { return nil }
        typealias InitFn = @convention(c) (AnyObject, Selector) -> AnyObject?
        return unsafeBitCast(method_getImplementation(initMethod),
                             to: InitFn.self)(raw, initSel) as? NSObject
    }

    private static func isClassObject(_ obj: AnyObject) -> Bool {
        guard let cls = object_getClass(obj) else { return false }
        return class_isMetaClass(cls)
    }

    private static func describeObject(_ obj: NSObject) -> String {
        "\(NSStringFromClass(type(of: obj)))\(Self.isClassObject(obj) ? "（类对象！）" : "")"
    }

    /// 把某个类**自己定义**的、名字含关键字的 selector 全列出来。
    private static func methods(matching keyword: String, on cls: AnyClass) -> String {
        var count: UInt32 = 0
        guard let list = class_copyMethodList(cls, &count) else { return "无" }
        defer { free(list) }
        var names: [String] = []
        for i in 0..<Int(count) {
            let name = NSStringFromSelector(method_getName(list[i]))
            if name.localizedCaseInsensitiveContains(keyword) { names.append(name) }
        }
        return names.isEmpty ? "无" : names.prefix(24).joined(separator: ", ")
    }

    /// 全进程扫一遍，找出**直接实现**该 selector 的类。
    private static func findClassDefining(_ sel: Selector) -> AnyClass? {
        let total = Int(objc_getClassList(nil, 0))
        guard total > 0 else { return nil }
        let buffer = UnsafeMutablePointer<AnyClass>.allocate(capacity: total)
        defer { buffer.deallocate() }
        let real = Int(objc_getClassList(AutoreleasingUnsafeMutablePointer(buffer), Int32(total)))
        for i in 0..<real {
            let cls: AnyClass = buffer[i]
            var count: UInt32 = 0
            guard let list = class_copyMethodList(cls, &count) else { continue }
            defer { free(list) }
            for j in 0..<Int(count) where method_getName(list[j]) == sel {
                return cls
            }
        }
        return nil
    }

    /// 给一个类拿可用的实例：优先 sharedInstance，其次 alloc/init。
    private static func instance(of cls: AnyClass) -> NSObject? {
        let sel = NSSelectorFromString("sharedInstance")
        if let method = class_getClassMethod(cls, sel) {
            typealias Fn0 = @convention(c) (AnyClass, Selector) -> AnyObject?
            if let obj = unsafeBitCast(method_getImplementation(method), to: Fn0.self)(cls, sel) as? NSObject,
               !Self.isClassObject(obj) {
                return obj
            }
        }
        let allocSel = NSSelectorFromString("alloc")
        guard let allocMethod = class_getClassMethod(cls, allocSel) else { return nil }
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> AnyObject?
        guard let raw = unsafeBitCast(method_getImplementation(allocMethod),
                                      to: AllocFn.self)(cls, allocSel) else { return nil }
        let initSel = NSSelectorFromString("init")
        guard let initMethod = class_getInstanceMethod(cls, initSel) else { return nil }
        typealias InitFn = @convention(c) (AnyObject, Selector) -> AnyObject?
        return unsafeBitCast(method_getImplementation(initMethod),
                             to: InitFn.self)(raw, initSel) as? NSObject
    }

    /// 单参数、无回调的入口（`sendVehicleCommandEx:` 之类）。
    @discardableResult
    private static func callOne(_ receiver: AnyObject, _ sel: Selector, arg: AnyObject?) -> Bool {
        guard let method = class_getInstanceMethod(type(of: receiver), sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(receiver, sel, arg)
        return true
    }

    private static func callVoid(_ receiver: AnyObject, _ name: String, _ arg: AnyObject?) {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: receiver), sel) else { return }
        typealias Fn1 = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn1.self)(receiver, sel, arg)
    }

    private static func readObject(_ receiver: NSObject, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: receiver), sel) else { return nil }
        typealias Fn0 = @convention(c) (AnyObject, Selector) -> AnyObject?
        return unsafeBitCast(method_getImplementation(method), to: Fn0.self)(receiver, sel)
    }

    private static func readInt64(_ receiver: NSObject, _ name: String) -> Int64? {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: receiver), sel) else { return nil }
        typealias Fn0 = @convention(c) (AnyObject, Selector) -> Int64
        return unsafeBitCast(method_getImplementation(method), to: Fn0.self)(receiver, sel)
    }

    /// 调「1 个对象 + 2 个 block」的接口。回调参数用裸指针接，避免 thunk 去 retain 非对象。
    private static func callTwoBlocks(
        _ receiver: AnyObject, _ name: String, arg: AnyObject?,
        success: @escaping @convention(block) (UnsafeMutableRawPointer?) -> Void,
        failure: @escaping @convention(block) (UnsafeMutableRawPointer?) -> Void
    ) -> Bool {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: receiver), sel) else { return false }
        let okObject = heapCopyBlock(unsafeBitCast(success, to: AnyObject.self))
        let errObject = heapCopyBlock(unsafeBitCast(failure, to: AnyObject.self))
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject, AnyObject) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(receiver, sel, arg, okObject, errObject)
        return true
    }

    /// `_Block_copy` 到堆并永久持有。
    ///
    /// Swift 的 block 字面量默认在栈上；这个类是 @MainActor，`await` 之后栈帧会被复用，
    /// 而 SDK 有可能把 block 裸指针存起来稍后再调 —— 不拷就等着 blr 到野地址。
    private static func heapCopyBlock(_ block: AnyObject) -> AnyObject {
        typealias CopyFn = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
        if let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "_Block_copy") {
            let fn = unsafeBitCast(sym, to: CopyFn.self)
            if let copied = fn(Unmanaged.passUnretained(block).toOpaque()) {
                let obj = unsafeBitCast(copied, to: AnyObject.self)
                retained.append(obj)
                return obj
            }
        }
        retained.append(block)
        return block
    }

    private nonisolated(unsafe) static var retained: [AnyObject] = []
}
#endif
