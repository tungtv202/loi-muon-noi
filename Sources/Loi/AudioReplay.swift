import Foundation
import AVFoundation

/// Explicit developer replay: no microphone, no external insertion, no dictation-history writes.
struct AudioReplayReport:Codable {
    var inputFile:String
    var original:String
    var edited:String
    var delivery:String
    var error:String
    var phases:[String]
    var hudVisibleWhileListening:Bool
    var hudVisibleAtCompletion:Bool
    var hudVisibleAfterDeadline:Bool
    var resultRetainedAfterHide:Bool
    var historyUnchanged:Bool
    var captureMicrophoneUID:String
    var clipboardMatchesResult:Bool? = nil
    var phaseMilliseconds:[String:Double]? = nil
    var audioStartup:AudioStartupMetrics? = nil
}
enum ReplayInput {
    static func read(_ url:URL) throws -> Data {
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatInt16,interleaved:false)
        guard file.fileFormat.sampleRate == 16000,file.fileFormat.channelCount == 1,file.length>0,file.length<=960000 else {
            throw APIError.message("Replay cần WAV mono 16 kHz, tối đa 60 giây.")
        }
        guard let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length)) else { throw APIError.message("Không mở được audio thử.") }
        try file.read(into:buffer)
        guard let samples=buffer.int16ChannelData?[0] else { throw APIError.message("Audio thử không chuyển được sang PCM16.") }
        return Data(bytes:samples,count:Int(buffer.frameLength)*2)
    }
}
