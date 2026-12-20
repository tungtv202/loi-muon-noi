import Foundation

struct AudioStartupMetrics:Codable {
    var firstAudioMilliseconds:Double?
    var microphoneReadyMilliseconds:Double?
    var streamReadyMilliseconds:Double?
    var bufferedFrames=0
    var receivedFrames=0
    var sentFrames=0
}

/// Retains the beginning of an utterance while the gateway connects. Never drops the prefix.
struct StartupAudioBuffer {
    private var bytes=Data()
    private var offset=0
    let limit:Int
    init(limit:Int = 16000*2*120) { self.limit=limit }
    var count:Int { bytes.count-offset }
    mutating func append(_ pcm:Data) throws {
        guard count+pcm.count <= limit else {
            throw APIError.message("Kết nối quá lâu; đã dừng để tránh mất phần đầu lời nói. Hãy thử lại khi máy chủ sẵn sàng.")
        }
        if offset > 0 { bytes=bytes.subdata(in:offset..<bytes.count); offset=0 }
        bytes.append(pcm)
    }
    mutating func take(maxBytes:Int = 32000) -> Data? {
        guard count>0 else { return nil }
        let end=min(bytes.count,offset+maxBytes)
        let chunk=bytes.subdata(in:offset..<end); offset=end
        if offset == bytes.count { bytes.removeAll(keepingCapacity:true); offset=0 }
        return chunk
    }
}

/// Cancelling a pending start must not allow a late microphone callback to restart capture.
final class MicStartRequest {
    let id=UUID()
    private let lock=NSLock()
    private var cancelled=false
    func cancel() { lock.lock(); cancelled=true; lock.unlock() }
    func check() throws {
        lock.lock(); let value=cancelled; lock.unlock()
        if value { throw CancellationError() }
    }
}
