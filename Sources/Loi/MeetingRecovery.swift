import Foundation

/// Recover old audio and manifests on a worker before permitting a new meeting.
enum MeetingRecovery {
    static func load(root:URL)->[MeetingRecord] {
        let store=LocalStore(root:root)
        var meetings:[MeetingRecord]=[]
        let parent=store.root.appendingPathComponent("recordings")
        let dirs=(try? FileManager.default.contentsOfDirectory(at:parent,includingPropertiesForKeys:nil)) ?? []
        for dir in dirs {
            guard var record=store.load(MeetingRecord.self,"recordings/\(dir.lastPathComponent)/manifest.json") else { continue }
            if let chunks=try? AudioArchive.recover(directory:dir.appendingPathComponent("audio")) { record.chunks=chunks }
            if record.state == "recording" || record.state == "paused" { record.state="interrupted"; record.endedAt=Date() }
            record.durationFrames=max(record.durationFrames,record.chunks.map{$0.startFrame+$0.frameCount}.max() ?? 0)
            if !record.exclusions.isEmpty,record.exclusions.last?.endFrame == nil { record.exclusions[record.exclusions.count-1].endFrame=record.durationFrames }
            meetings.append(record)
            try? store.save(record,"recordings/\(record.id)/manifest.json")
        }
        return meetings.sorted{$0.date>$1.date}
    }
}
