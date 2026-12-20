import Foundation

struct ServerPressure {
    private var delayedSamples=0
    mutating func observe(_ sample:[String:Any]?) -> String? {
        guard let sample else { delayedSamples=0; return nil }
        let delayed=(sample["asrWaitMs"] as? Int ?? 0)>=2000 || (sample["asrActiveMs"] as? Int ?? 0)>10000
        delayedSamples=delayed ? delayedSamples+1:0
        return delayedSamples>=2 ? "Nhận dạng đang chậm":nil
    }
    static func processing(_ phase:String) -> Bool { ["finalizing","editing","translating"].contains(phase) }
}
