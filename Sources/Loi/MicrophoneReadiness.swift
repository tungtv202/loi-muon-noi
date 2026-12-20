import Foundation

/// Session opening is not readiness. Only a nonempty, in-session PCM callback is.
struct MicrophoneReadiness {
    private var session:UUID?
    private var began:TimeInterval=0
    private(set) var firstPCM:TimeInterval?
    mutating func begin(_ id:UUID,at time:TimeInterval) { session=id; began=time; firstPCM=nil }
    mutating func receive(_ id:UUID,at time:TimeInterval,frames:Int)->Bool {
        guard session == id,firstPCM == nil,frames>0,time>=began else { return false }
        firstPCM=time; return true
    }
    func timedOut(_ id:UUID,at time:TimeInterval,timeout:TimeInterval=8)->Bool {
        session == id && firstPCM == nil && time-began>=timeout
    }
    mutating func stop() { session=nil }
}
