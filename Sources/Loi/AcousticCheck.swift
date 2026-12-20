import AppKit
import AVFoundation
import Combine
import CoreAudio

/// Opt-in acoustic regression: speaker playback starts at the same trigger as microphone startup.
/// CUA clicks the normal Start button; the real capture/router/gateway/finalizer handles the audio.
@MainActor final class AcousticCheck {
    private static var active:AcousticCheck?
    private let engine=AVAudioEngine()
    private let player=AVAudioPlayerNode()
    private let file:AVAudioFile
    private let duration:Double
    private var subscription:AnyCancellable?
    private var audio=Data()
    private var started=false
    private var began=0.0
    private var runID=UUID()
    private var runs=[[String:Any]]()
    private var phases=[String]()
    private var readyHadPCM=false
    private init(url:URL) throws {
        file=try AVAudioFile(forReading:url)
        duration=Double(file.length)/file.fileFormat.sampleRate
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var size:UInt32=0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size) == noErr else { throw APIError.message("Không đọc được thiết bị phát thử.") }
        var devices=[AudioDeviceID](repeating:0,count:Int(size)/MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&devices) == noErr else { throw APIError.message("Không đọc được loa Mac.") }
        let builtIn=devices.first { device in
            var transport:UInt32=0,bytes:UInt32=4
            var property=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyTransportType,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(device,&property,0,nil,&bytes,&transport) == noErr,transport == kAudioDeviceTransportTypeBuiltIn else { return false }
            property.mSelector=kAudioDevicePropertyStreams; property.mScope=kAudioDevicePropertyScopeOutput
            return AudioObjectGetPropertyDataSize(device,&property,0,nil,&bytes) == noErr && bytes>0
        }
        guard var device=builtIn,let unit=engine.outputNode.audioUnit else { throw APIError.message("Không tìm thấy loa Mac để thử acoustic.") }
        // Route only this test player's output. Never change the system default, volume or mute.
        guard AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&device,UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { throw APIError.message("Không phát thử riêng qua loa Mac được.") }
        engine.attach(player); engine.connect(player,to:engine.mainMixerNode,format:file.processingFormat)
        engine.prepare(); try engine.start()
    }
    static func configure(state:AppState,input:URL,report:URL) throws {
        let check=try AcousticCheck(url:input); active=check
        state.acousticCheck=true
        state.onAcousticCheckBegin={ [weak state,weak check] in
            guard let state,let check else { return }
            state.raw=""; state.result=""
            check.started=true; check.audio=Data(); check.began=ProcessInfo.processInfo.systemUptime
            check.phases=[]; check.readyHadPCM=false
            check.runID=UUID(); let current=check.runID
            check.player.stop(); check.player.scheduleFile(check.file,at:nil); check.player.play()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds:UInt64((check.duration+0.5)*1_000_000_000))
                if check.runID == current,check.started,state.isDictating { state.endDictation() }
            }
        }
        state.onAcousticCheckPCM={ [weak check] pcm in
            guard let check,check.audio.count+pcm.count<=1_920_000 else { return }
            check.audio.append(pcm)
        }
        check.subscription=state.$phase.removeDuplicates().sink { [weak state,weak check] phase in
            guard let state,let check,check.started else { return }
            check.phases.append(phase)
            if phase == "listening" { check.readyHadPCM=state.startupMetrics.firstAudioMilliseconds != nil || !check.audio.isEmpty }
            guard phase == "idle" else { return }
            check.started=false; check.player.stop()
            let metrics=(try? JSONSerialization.jsonObject(with:JSONEncoder().encode(state.startupMetrics))) ?? [:]
            let reference="Cộng hòa xã hội chủ nghĩa Việt Nam độc lập tự do hạnh phúc"
            check.runs.append(["original":state.raw,"edited":state.result,"error":state.error,
                "audioStartup":metrics,"durationMilliseconds":(ProcessInfo.processInfo.systemUptime-check.began)*1000,
                "wordErrors":RecognitionScore.compare(reference:reference,hypothesis:state.raw).errors,
                "historyCount":state.history.count,"microphoneUIDAtCompletion":state.capture.activeMicUID,
                "phases":check.phases,"listeningHadPCM":check.readyHadPCM])
            let directory=report.deletingLastPathComponent()
            let wav=directory.appendingPathComponent("acoustic-\(check.runs.count).wav")
            try? TextTools.wav(check.audio).write(to:wav,options:.atomic)
            try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:wav.path)
            try? JSONSerialization.data(withJSONObject:check.runs,options:[.prettyPrinted,.sortedKeys]).write(to:report,options:.atomic)
            try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:report.path)
        }
    }
}
