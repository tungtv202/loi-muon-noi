import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

struct AudioDevice: Identifiable { var id:String; var name:String }
struct AudioPacket { var source:String; var hostTime:Double; var pcm:Data }

final class PCMConverter {
    private var converter:AVAudioConverter?
    private var inputFormat:AVAudioFormat?
    private var nextOutputTime:Double?
    private var expectedInputTime:Double?
    private(set) var outputHostTime=0.0
    private let outputFormat=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!
    func startsNewTimeline(_ sample:CMSampleBuffer) -> Bool {
        guard let expectedInputTime,let desc=CMSampleBufferGetFormatDescription(sample) else { return false }
        return abs(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))-expectedInputTime)>0.05 || inputFormat != AVAudioFormat(cmAudioFormatDescription:desc)
    }
    func convert(_ sample:CMSampleBuffer) -> Data? {
        guard let desc=CMSampleBufferGetFormatDescription(sample) else { return nil }
        let format=AVAudioFormat(cmAudioFormatDescription:desc)
        guard let input=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))) else { return nil }
        input.frameLength=input.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(input.frameLength),into:input.mutableAudioBufferList) == noErr else { return nil }
        if startsNewTimeline(sample) { converter?.reset(); nextOutputTime=nil }
        expectedInputTime=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))+Double(input.frameLength)/format.sampleRate
        if inputFormat != format { nextOutputTime=nil; converter=AVAudioConverter(from:format,to:outputFormat); converter?.downmix=true; inputFormat=format }
        if nextOutputTime == nil { nextOutputTime=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)) }
        guard let converter,let output=AVAudioPCMBuffer(pcmFormat:outputFormat,frameCapacity:AVAudioFrameCount(Double(input.frameLength)*16000/format.sampleRate+64)) else { return nil }
        var consumed=false,error:NSError?
        converter.convert(to:output,error:&error) { _,status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed=true; status.pointee = .haveData; return input
        }
        guard error == nil,output.frameLength > 0,let ptr=output.int16ChannelData?[0] else { return nil }
        outputHostTime=nextOutputTime ?? 0
        nextOutputTime=outputHostTime+Double(output.frameLength)/16000
        return Data(bytes:ptr,count:Int(output.frameLength)*2)
    }
    func flush() -> Data {
        guard let converter else { return Data() }
        var data=Data()
        outputHostTime=nextOutputTime ?? 0
        for _ in 0..<8 {
            let output=AVAudioPCMBuffer(pcmFormat:outputFormat,frameCapacity:4096)!
            var error:NSError?
            let status=converter.convert(to:output,error:&error) { _,flag in flag.pointee = .endOfStream; return nil }
            guard error == nil else { break }
            if let ptr=output.int16ChannelData?[0],output.frameLength>0 { data.append(Data(bytes:ptr,count:Int(output.frameLength)*2)) }
            if status == .endOfStream || output.frameLength == 0 { break }
        }
        nextOutputTime=outputHostTime+Double(data.count/2)/16000
        return data
    }
}
final class AudioCapture:NSObject,AVCaptureAudioDataOutputSampleBufferDelegate,SCStreamOutput,SCStreamDelegate {
    private let queue=DispatchQueue(label:"loi.capture",qos:.userInteractive)
    private var micSession:AVCaptureSession?
    private var configuredMicUID=""
    private var micOwner:UUID?
    private var micObserver:NSObjectProtocol?
    private let deviceLock=NSLock()
    private var micID=""
    var activeMicUID:String { deviceLock.lock(); defer { deviceLock.unlock() }; return micID }
    private var stream:SCStream?
    private var converters:[String:PCMConverter]=[:]
    var onPacket:((AudioPacket)->Void)?
    var onError:((String)->Void)?
    static func devices() -> [AudioDevice] {
        AVCaptureDevice.devices(for:.audio).map { AudioDevice(id:$0.uniqueID,name:$0.localizedName) }
    }
    static func microphonePermission() async -> Bool {
        if AVCaptureDevice.authorizationStatus(for:.audio) == .authorized { return true }
        return await AVCaptureDevice.requestAccess(for:.audio)
    }
    func startMic(uid:String,request:MicStartRequest? = nil) async throws {
        try request?.check()
        guard await Self.microphonePermission() else { throw APIError.message("Cần quyền Microphone để nghe giọng nói.") }
        try request?.check()
        try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
            queue.async { [self] in
                do {
                    try request?.check()
                    if micSession?.isRunning == true { micOwner=request?.id; continuation.resume(); return }
                    let device=uid.isEmpty ? AVCaptureDevice.default(for:.audio) : AVCaptureDevice(uniqueID:uid)
                    guard let device else { throw APIError.message("Microphone đã chọn không còn kết nối.") }
                    // Keep the stopped graph for a quick restart, without recording while idle.
                    if micSession == nil || configuredMicUID != device.uniqueID {
                        if let micObserver { NotificationCenter.default.removeObserver(micObserver) }
                        let session=AVCaptureSession()
                        let input=try AVCaptureDeviceInput(device:device)
                        guard session.canAddInput(input) else { throw APIError.message("Không mở được microphone.") }
                        session.addInput(input)
                        let output=AVCaptureAudioDataOutput()
                        output.setSampleBufferDelegate(self,queue:queue)
                        guard session.canAddOutput(output) else { throw APIError.message("Không lấy được audio microphone.") }
                        session.addOutput(output)
                        micSession=session; configuredMicUID=device.uniqueID
                        micObserver=NotificationCenter.default.addObserver(forName:.AVCaptureSessionRuntimeError,object:session,queue:nil) { [weak self] _ in
                            self?.onError?("Microphone gặp lỗi. Bản thu từ nguồn này đã tạm dừng.")
                        }
                    }
                    try request?.check()
                    micSession?.startRunning()
                    guard micSession?.isRunning == true else { throw APIError.message("Microphone chưa bắt đầu thu được.") }
                    do { try request?.check() } catch { micSession?.stopRunning(); throw error }
                    micOwner=request?.id
                    deviceLock.lock(); micID=device.uniqueID; deviceLock.unlock()
                    continuation.resume()
                } catch { continuation.resume(throwing:error) }
            }
        }
    }
    func stopMic(owner:UUID? = nil) async {
        await withCheckedContinuation { c in queue.async { [self] in
            guard owner == nil || micOwner == owner else { c.resume(); return }
            micSession?.stopRunning(); flush("mic"); micOwner=nil
            deviceLock.lock(); micID=""; deviceLock.unlock()
            converters.removeValue(forKey:"mic"); c.resume()
        } }
    }
    func startSystem(application:String) async throws {
        if stream != nil { return }
        let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        guard let display=content.displays.first else { throw APIError.message("Không tìm thấy display để thu âm hệ thống.") }
        let filter:SCContentFilter
        if application.isEmpty {
            let own=content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            filter=SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
        } else {
            let selected=content.applications.filter { $0.bundleIdentifier == application }
            guard !selected.isEmpty else { throw APIError.message("Ứng dụng muốn thu audio chưa chạy.") }
            filter=SCContentFilter(display:display,including:selected,exceptingWindows:[])
        }
        let config=SCStreamConfiguration()
        config.width=2; config.height=2; config.minimumFrameInterval=CMTime(value:1,timescale:1)
        config.capturesAudio=true; config.excludesCurrentProcessAudio=true
        config.sampleRate=48000; config.channelCount=2
        let new=SCStream(filter:filter,configuration:config,delegate:self)
        try new.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue)
        try await new.startCapture(); stream=new
    }
    static func applications() async throws -> [AudioDevice] {
        let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        var seen=Set<String>()
        return content.applications.filter { !$0.bundleIdentifier.isEmpty && seen.insert($0.bundleIdentifier).inserted }
            .map { AudioDevice(id:$0.bundleIdentifier,name:$0.applicationName) }.sorted { $0.name < $1.name }
    }
    func stopSystem() async { if let stream { try? await stream.stopCapture() }; stream=nil
        await withCheckedContinuation { c in queue.async { [self] in flush("system"); converters.removeValue(forKey:"system"); c.resume() } }
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection) { process(sampleBuffer,source:"mic") }
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        if type == .audio { process(sampleBuffer,source:"system") }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) { onError?("Thu âm hệ thống gián đoạn: \(error.localizedDescription)") }
    private func flush(_ source:String) {
        guard let converter=converters[source] else { return }
        let pcm=converter.flush()
        if !pcm.isEmpty { onPacket?(AudioPacket(source:source,hostTime:converter.outputHostTime,pcm:pcm)) }
    }
    private func process(_ sample:CMSampleBuffer,source:String) {
        let converter=converters[source] ?? PCMConverter(); converters[source]=converter
        if converter.startsNewTimeline(sample) { flush(source) }
        guard let pcm=converter.convert(sample) else { return }
        let time=converter.outputHostTime
        guard time.isFinite else { return }
        onPacket?(AudioPacket(source:source,hostTime:time,pcm:pcm))
    }
}

/// Gate uses sample timestamps, so callbacks arriving after keyup retain the original route.
final class AudioGate {
    struct Interval { var start:Double; var end:Double? }
    private let lock=NSLock()
    private var excluded:[Interval]=[]
    private var dictation:[Interval]=[]
    private var committed = -Double.infinity
    private var failed=false
    var isFailClosed:Bool { lock.lock(); defer { lock.unlock() }; return failed }
    func reset() { lock.lock(); defer { lock.unlock() }; excluded=[]; dictation=[]; committed = -.infinity; failed=false }
    @discardableResult func begin(_ time:Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if excluded.last?.end == nil && !excluded.isEmpty { return !failed }
        if time < committed { failed=true }
        excluded.append(Interval(start:time,end:nil)); return !failed
    }
    func listen(_ time:Double) { lock.lock(); defer { lock.unlock() }; dictation.append(Interval(start:time,end:nil)) }
    func end(_ time:Double) {
        lock.lock(); defer { lock.unlock() }
        if !excluded.isEmpty,excluded[excluded.count-1].end == nil { excluded[excluded.count-1].end=time }
        if !dictation.isEmpty,dictation[dictation.count-1].end == nil { dictation[dictation.count-1].end=time }
    }
    func route(_ packet:AudioPacket) -> (Data,[(Double,Data)]) {
        guard packet.source == "mic" else { return (packet.pcm,[]) }
        lock.lock(); defer { lock.unlock() }
        let count=packet.pcm.count/2, start=packet.hostTime,end=start+Double(count)/16000
        committed=max(committed,end)
        var meeting=failed ? Data(repeating:0,count:packet.pcm.count) : packet.pcm
        func bounds(_ interval:Interval)->Range<Int>? {
            let lo=max(0,Int(((interval.start-start)*16000).rounded(.down)))
            let hi=min(count,Int((((interval.end ?? end)-start)*16000).rounded(.up)))
            return hi > lo ? lo..<hi : nil
        }
        for interval in excluded { if let range=bounds(interval) { meeting.replaceSubrange(range.lowerBound*2..<range.upperBound*2,with:repeatElement(UInt8(0),count:range.count*2)) } }
        let parts=dictation.compactMap { interval -> (Double,Data)? in
            guard let range=bounds(interval) else { return nil }
            return (start+Double(range.lowerBound)/16000,packet.pcm.subdata(in:range.lowerBound*2..<range.upperBound*2))
        }
        return (meeting,parts)
    }
}

final class AudioRouter {
    let gate=AudioGate()
    private let queue=DispatchQueue(label:"loi.router",qos:.userInteractive)
    private let destinationLock=NSLock()
    private var destination:AudioArchive?
    private var sources:Set<String>=[]
    func setArchive(_ archive:AudioArchive?,sources:[String] = []) { destinationLock.lock(); destination=archive; self.sources=Set(sources); destinationLock.unlock() }
    var onMeeting:((AudioPacket)->Void)?
    var onLevel:((Double)->Void)?
    private var lastMeterTimes:[String:Double]=[:]
    var onSourceLevel:((String,Double)->Void)?
    var onDictation:((Double,Data)->Void)?
    func receive(_ packet:AudioPacket) {
        // Visual feedback does not need to wait for the archive's privacy holdback.
        queue.async { [self] in
            if packet.hostTime-(lastMeterTimes[packet.source] ?? 0)>0.09 {
                lastMeterTimes[packet.source]=packet.hostTime
                let level=packet.pcm.withUnsafeBytes { buffer -> Double in
                    let samples=buffer.bindMemory(to:Int16.self); guard !samples.isEmpty else { return 0 }
                    return sqrt(samples.reduce(0.0){$0+pow(Double($1)/32768,2)}/Double(samples.count))
                }
                let value=min(1,level*8)
                if packet.source == "mic" { onLevel?(value) }
                onSourceLevel?(packet.source,value)
            }
        }
        // A short holdback lets key events be applied before mic samples become durable.
        queue.asyncAfter(deadline:.now()+0.18) { [self] in
            let (meeting,parts)=gate.route(packet)
            let sanitized=AudioPacket(source:packet.source,hostTime:packet.hostTime,pcm:meeting)
            destinationLock.lock(); let archive=destination,enabled=sources.contains(packet.source); destinationLock.unlock()
            if enabled { archive?.append(sanitized) }
            onMeeting?(sanitized)
            for (time,pcm) in parts { onDictation?(time,pcm) }
        }
    }
    func drain() async { try? await Task.sleep(nanoseconds:250_000_000); await withCheckedContinuation { c in queue.async { c.resume() } } }
}

/// Finite WAV chunks are authoritative. Metadata is rebuilt from finalized filenames after a crash.
final class AudioArchive {
    struct Writer { var file:FileHandle; var url:URL; var start:Int; var count:Int; var syncedAt:Double }
    let directory:URL
    let origin:Double
    private let queue=DispatchQueue(label:"loi.archive",qos:.userInitiated)
    private var writers:[String:Writer]=[:]
    private var next:[String:Int]=[:]
    private var stopped=false
    private let admission=NSLock()
    private var queuedBytes=0
    var onChunk:((AudioChunk)->Void)?
    var onLive:((String,Int,Int,Data)->Void)?
    var onError:((String)->Void)?
    init(directory:URL,origin:Double) throws {
        self.directory=directory; self.origin=origin
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:directory.path)
    }
    func append(_ packet:AudioPacket) {
        admission.lock()
        if queuedBytes+packet.pcm.count>2_000_000 { admission.unlock(); onError?("Ổ đĩa không theo kịp audio. Đã tạm dừng để tránh mất dữ liệu âm thầm."); return }
        queuedBytes += packet.pcm.count; admission.unlock()
        queue.async { [self] in
            defer { admission.lock(); queuedBytes -= packet.pcm.count; admission.unlock() }
            guard !stopped else { return }
            do {
                var start=max(0,Int(((packet.hostTime-origin)*16000).rounded()))
                var data=packet.pcm
                if packet.hostTime < origin {
                    let skip=min(data.count/2,Int(((origin-packet.hostTime)*16000).rounded(.up)))
                    data.removeFirst(skip*2)
                }
                guard !data.isEmpty else { return }
                if let expected=next[packet.source] {
                    let delta=start-expected
                    if abs(delta)<800 { start=expected }
                    else if delta < 0 { let skip=min(-delta,data.count/2); data.removeFirst(skip*2); start=expected }
                    else { try close(packet.source) }
                }
                var offset=0
                while offset<data.count {
                    if writers[packet.source] == nil { try open(packet.source,start:start+offset/2) }
                    var writer=writers[packet.source]!
                    let count=min(data.count-offset,(80000-writer.count)*2)
                    let part=data.subdata(in:offset..<offset+count)
                    try writer.file.write(contentsOf:part); writer.count += count/2
                    if ProcessInfo.processInfo.systemUptime-writer.syncedAt > 1 {
                        try writer.file.synchronize(); writer.syncedAt=ProcessInfo.processInfo.systemUptime
                    }
                    writers[packet.source]=writer
                    onLive?(packet.source,writer.start,start+offset/2,part)
                    offset += count
                    if writer.count == 80000 { try close(packet.source) }
                }
                next[packet.source]=start+data.count/2
            } catch {
                stopped=true
                onError?("Không lưu được audio trên Mac: \(error.localizedDescription). Đã dừng ghi.")
            }
        }
    }
    private func open(_ source:String,start:Int) throws {
        let url=directory.appendingPathComponent("\(source)_\(start).partial")
        FileManager.default.createFile(atPath:url.path,contents:TextTools.wav(Data()),attributes:[.posixPermissions:0o600])
        let file=try FileHandle(forUpdating:url); try file.seekToEnd()
        writers[source]=Writer(file:file,url:url,start:start,count:0,syncedAt:ProcessInfo.processInfo.systemUptime)
    }
    private func close(_ source:String) throws {
        guard let writer=writers.removeValue(forKey:source) else { return }
        try writer.file.seek(toOffset:0)
        var header=TextTools.wav(Data())
        var size=UInt32(36+writer.count*2).littleEndian
        withUnsafeBytes(of:&size){header.replaceSubrange(4..<8,with:$0)}
        size=UInt32(writer.count*2).littleEndian
        withUnsafeBytes(of:&size){header.replaceSubrange(40..<44,with:$0)}
        try writer.file.write(contentsOf:header); try writer.file.synchronize(); try writer.file.close()
        let final=writer.url.deletingPathExtension().appendingPathExtension("wav")
        try FileManager.default.moveItem(at:writer.url,to:final)
        onChunk?(AudioChunk(id:"\(source)_\(writer.start)",source:source,startFrame:writer.start,frameCount:writer.count,filename:final.lastPathComponent))
    }
    func flush() async {
        await withCheckedContinuation { c in queue.async { [self] in
            do { for source in Array(writers.keys) { try close(source) } } catch { onError?("Không hoàn thiện được audio: \(error.localizedDescription)") }
            next=[:]; c.resume()
        } }
    }
    func stop() async { await withCheckedContinuation { c in queue.async { [self] in
        stopped=true
        do { for source in Array(writers.keys) { try close(source) } } catch { onError?("Không hoàn thiện được audio.") }
        c.resume()
    } } }
    static func recover(directory:URL) throws -> [AudioChunk] {
        let urls=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? []
        var chunks:[AudioChunk]=[]
        for original in urls where ["partial","wav"].contains(original.pathExtension) {
            let parts=original.deletingPathExtension().lastPathComponent.split(separator:"_")
            guard parts.count == 2,let start=Int(parts[1]),["mic","system"].contains(String(parts[0])) else { continue }
            let size=(try original.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
            guard size>44 else { try? FileManager.default.removeItem(at:original); continue }
            let frames=(size-44)/2
            var url=original
            if original.pathExtension == "partial" {
                let file=try FileHandle(forUpdating:original)
                var header=TextTools.wav(Data()),a=UInt32(36+frames*2).littleEndian,b=UInt32(frames*2).littleEndian
                withUnsafeBytes(of:&a){header.replaceSubrange(4..<8,with:$0)}; withUnsafeBytes(of:&b){header.replaceSubrange(40..<44,with:$0)}
                try file.seek(toOffset:0); try file.write(contentsOf:header); try file.truncate(atOffset:UInt64(44+frames*2)); try file.synchronize(); try file.close()
                url=original.deletingPathExtension().appendingPathExtension("wav"); try FileManager.default.moveItem(at:original,to:url)
            }
            chunks.append(AudioChunk(id:"\(parts[0])_\(start)",source:String(parts[0]),startFrame:start,frameCount:frames,filename:url.lastPathComponent))
        }
        return chunks.sorted { $0.startFrame<$1.startFrame }
    }
}
