import Foundation
import SwiftUI
import AVFoundation

struct RecognitionScore:Codable {
    var errors:Int
    var referenceTokens:Int
    var percent:Double { referenceTokens == 0 ? 0 : Double(errors)*100/Double(referenceTokens) }
    static func tokens(_ text:String)->[String] {
        let normalized=text.precomposedStringWithCanonicalMapping.lowercased()
        return String(String.UnicodeScalarView(normalized.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) ? $0:UnicodeScalar(32)! })).split(whereSeparator:\.isWhitespace).prefix(500).map(String.init)
    }
    static func compare(reference:String,hypothesis:String)->RecognitionScore {
        let a=tokens(reference),b=tokens(hypothesis)
        var previous=Array(0...b.count)
        for (i,word) in a.enumerated() {
            var current=[i+1]+Array(repeating:0,count:b.count)
            for (j,other) in b.enumerated() { current[j+1]=min(previous[j+1]+1,current[j]+1,previous[j]+(word == other ? 0:1)) }
            previous=current
        }
        return RecognitionScore(errors:previous[b.count],referenceTokens:a.count)
    }
}
struct DiagnosticResult:Identifiable,Codable {
    var id:String
    var model:String
    var text:String
    var seconds:Double
    var score:RecognitionScore
}
@MainActor final class DiagnosticRunner:ObservableObject {
    @Published var enabled=false
    @Published var reference="Bạn kiểm tra giúp mình API đăng nhập viết bằng TypeScript. Thêm unit test, tạo pull request trên GitHub rồi deploy bằng Docker. Chưa triển khai production hôm nay."
    @Published var status=""
    @Published var results:[DiagnosticResult]=[]
    @Published var audioURL:URL?
    @Published var rms=0.0
    @Published var clipping=0.0
    private var capturing=false
    private var pcm=Data()
    private var savedReference=""
    private var task:Task<Void,Never>?
    private var player:AVAudioPlayer?
    func start() { capturing=enabled && !reference.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty; pcm=Data(); savedReference=reference; if enabled && !capturing { status="Nhập câu bạn sẽ đọc trước khi thử." }; if capturing { status="Chờ mic sẵn sàng; đọc đúng câu mẫu rồi dừng."; results=[] } }
    func append(_ data:Data) {
        guard capturing else { return }
        guard pcm.count+data.count<=1_920_000 else { capturing=false; pcm=Data(); status="Bản thử tối đa 60 giây; hãy đọc một câu ngắn."; return }
        pcm.append(data)
    }
    func cancelCapture() { capturing=false; pcm=Data() }
    func finish(api:ModelAPI) {
        guard capturing else { return }; capturing=false
        let data=pcm; pcm=Data()
        guard data.count>=6400 else { status="Chưa đủ audio để so sánh."; return }
        let id=UUID().uuidString,expected=savedReference
        let directory=LocalStore().root.appendingPathComponent("diagnostics/"+id)
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let url=directory.appendingPathComponent("audio.wav")
            try TextTools.wav(data).write(to:url,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            audioURL=url
            data.withUnsafeBytes { buffer in
                let samples=buffer.bindMemory(to:Int16.self)
                rms=sqrt(samples.reduce(0.0){$0+pow(Double($1)/32768,2)}/Double(samples.count))
                clipping=Double(samples.filter{abs(Int($0))>=32760}.count)/Double(samples.count)*100
            }
            task?.cancel()
            task=Task {
                var output:[DiagnosticResult]=[]
                for model in ["turbo","large-v3"] {
                    do {
                        try Task.checkCancellation(); status="Đang thử \(model) trên cùng bản thu…"
                        try await api.warm(role:"asr",model:model)
                        let start=Date()
                        let segments=try await api.transcribe(file:url,runID:id+model,source:"diagnostic",start:0,model:model,purpose:"benchmark",vocabulary:"")
                        try Task.checkCancellation()
                        let text=segments.map(\.text).joined(separator:" ")
                        output.append(DiagnosticResult(id:model,model:model,text:text,seconds:Date().timeIntervalSince(start),score:RecognitionScore.compare(reference:expected,hypothesis:text)))
                        results=output
                    } catch { if !Task.isCancelled { status="Thử \(model) chưa thành công: \(error.localizedDescription)" }; return }
                }
                status="Đã so cùng audio, không dùng câu mẫu làm gợi ý ASR. Bản thu được giữ trong diagnostics tới khi bạn xóa."
                let report=DiagnosticReport(reference:expected,results:output,rms:rms,clipping:clipping)
                try? JSONEncoder().encode(report).write(to:directory.appendingPathComponent("report.json"),options:.atomic)
            }
        } catch { status="Không lưu được bản thử: \(error.localizedDescription)" }
    }
    func play() { guard let audioURL else { return }; player=try? AVAudioPlayer(contentsOf:audioURL); player?.play() }
    func delete() {
        task?.cancel(); player?.stop()
        if let audioURL { try? FileManager.default.removeItem(at:audioURL.deletingLastPathComponent()) }
        audioURL=nil; results=[]; status="Đã xóa bản thử."; enabled=false
    }
    struct DiagnosticReport:Codable { var reference:String; var results:[DiagnosticResult]; var rms:Double; var clipping:Double }
}
struct DiagnosticView:View {
    @Environment(\.loiTheme) private var theme
    @ObservedObject var runner:DiagnosticRunner
    let busy:Bool
    var body:some View {
        Card {
            VStack(alignment:.leading,spacing:12) {
                Text("Thử độ chính xác với giọng của bạn").font(.headline)
                Toggle("Lưu bản thu thử để so hai model",isOn:$runner.enabled).disabled(busy)
                Text("Chỉ bật khi thử: audio lưu riêng trên Mac, gửi tới máy chủ và giữ tới khi bạn xóa. Không đưa vào cuộc họp. Tắt mặc định khi mở app.").font(.caption).foregroundStyle(theme.muted)
                if runner.enabled {
                    InputField("Đoạn văn đối chiếu") {
                        LoiTextEditor(text:$runner.reference,label:"Đoạn văn đối chiếu",height:110).disabled(busy)
                    }
                    Text("Bật chế độ này, bấm Bắt đầu nói, chờ Đang nghe, đọc đúng câu rồi bấm Dừng.").font(.callout)
                }
                if !runner.status.isEmpty { Text(runner.status).font(.callout).foregroundStyle(theme.muted) }
                if runner.audioURL != nil {
                    HStack { Button("Nghe lại bản thu") { runner.play() }; Button("Xóa bản thử",role:.destructive) { runner.delete() }; Text("RMS \(runner.rms,specifier:"%.4f") · clipping \(runner.clipping,specifier:"%.2f")%").font(.caption).foregroundStyle(theme.muted) }
                }
                ForEach(runner.results) { result in
                    VStack(alignment:.leading,spacing:6) {
                        Text("\(result.model) · lỗi token \(result.score.percent,specifier:"%.1f")% (\(result.score.errors)/\(result.score.referenceTokens)) · \(result.seconds,specifier:"%.2f")s").font(.subheadline.weight(.medium))
                        Text(result.text).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
