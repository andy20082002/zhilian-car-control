import Foundation

public enum ControlParameterOptions {
    public static let seats: [(key: String, title: String)] = [("mSeat","主驾"),("pSeat","副驾"),("blSeat","二排左侧"),("bmSeat","二排中间"),("brSeat","二排右侧"),("thrLeftSeat","三排左侧"),("thrRightSeat","三排右侧")]
    public static func seatKeys(platform: String) -> Set<String> {
        var result = Set<String>()
        for (key, _) in seats {
            if platform != "0" && key.hasPrefix("thr") { continue }
            result.insert(key + "Heating")
            if platform != "2" || ["mSeat","pSeat"].contains(key) { result.insert(key + "Airy") }
        }
        return result
    }
    public static func seatTitle(_ key: String) -> String? { seats.first(where: { key == $0.key + "Heating" || key == $0.key + "Airy" })?.title }
    public static func gradeTitle(_ grade: String) -> String {
        ["0":"关闭", "1":"低档", "2":"中档", "3":"高档", "4":"最高档"][grade] ?? "原设置（\(grade)档）"
    }
    public static func choices(action: String, key: String) -> [(String, String)]? {
        if let choices = STSPFeatureOptions.choices(action: action, key: key) { return choices }
        if action == "seat", seatTitle(key) != nil { return (0...(key.hasPrefix("thr") ? 4 : 3)).map { (String($0), gradeTitle(String($0))) } }
        if key == "times" { return ["5","10","15","20","30"].map { ($0, $0 + " 分钟") } }
        if key == "skylightType" { return [("0", "电动天窗"), ("1", "全景天窗")] }
        if key == "temperature" { return (16...30).map { (String($0), "\($0)℃") } }
        if key == "airControlType" { return [("0","关闭空调"),("1","开启空调")] }
        if key == "lockType" { return [("0","锁车"),("1","解锁")] }
        if key == "controlType" {
            switch action {
            case "window", "sunroof": return [("0","关闭"),("1","打开"),("2","通风")]
            case "tailgate": return [("0","关闭尾门"),("1","打开尾门")]
            case "engine": return [("0","熄火"),("1","启动")]
            case "charge_start_stop_control": return [("0","停止充电"),("1","开始充电")]
            case "steering_wheel_control": return [("0","关闭加热"),("1","开启加热")]
            case "find_car": return [("3","鸣笛闪灯")]
            default: break
            }
        }
        if key == "frontDefrosting", action == "air" { return [("0","关闭前挡除霜"),("1","开启前挡除霜")] }
        return nil
    }
}
