import Foundation

enum GatewayReadyState:String,Codable {
    case preparing,ready,offline,sleeping,modelUnavailable,gpuUnavailable
    var title:String {
        switch self {
        case .preparing: return "máy chủ · Đang chuẩn bị…"
        case .ready: return "máy chủ · Sẵn sàng"
        case .offline: return "máy chủ · Chưa kết nối — đang thử lại"
        case .modelUnavailable: return "máy chủ · Đã kết nối · Model chưa sẵn sàng"
        case .gpuUnavailable: return "máy chủ · Đã kết nối · GPU chưa sẵn sàng"
        case .sleeping: return "máy chủ · Tạm nghỉ"
        }
    }
}

/// The gateway answered, but inference is unavailable. Transport failures stay offline.
struct GatewayPreparationFailure:LocalizedError {
    let state:GatewayReadyState
    let message:String
    var errorDescription:String? { message }
}

struct PreparationIdentity:Hashable {
    let endpoint:String,asr:String,text:String,sshHost:String
    let tunnel:Bool,polish:Bool
    init(_ config:Configuration) {
        endpoint=config.gatewayURL; tunnel=config.manageTunnel;sshHost=config.effectiveSSHHost
        asr=config.asrModel; text=config.textModel; polish=config.polish
    }
}

/// Launch, periodic refresh and the shortcut share one preparation; failed attempts are retried.
@MainActor final class GatewayReadiness {
    private let cache:PreparationCache<PreparationIdentity,Bool>
    private var epoch=UUID()
    private(set) var state:GatewayReadyState = .preparing
    private(set) var completedChecks=0
    var onChange:((GatewayReadyState)->Void)?
    init(now:@escaping ()->TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        cache=PreparationCache(now:now)
    }
    private func update(_ value:GatewayReadyState) {
        if state != value { state=value; onChange?(value) }
    }
    func ensure(_ identity:PreparationIdentity,load:@escaping @MainActor () async throws -> Void) async throws {
        let current=epoch
        do {
            _ = try await cache.value(for:identity,ttl:10) { [self] in
                if state == .offline || state == .sleeping { update(.preparing) }
                try await load()
                try Task.checkCancellation()
                completedChecks += 1
                return true
            }
            guard current == epoch else { throw CancellationError() }
            update(.ready)
        } catch {
            if current == epoch,!(error is CancellationError) { update((error as? GatewayPreparationFailure)?.state ?? .offline) }
            throw error
        }
    }
    func invalidate(sleeping:Bool = false) {
        epoch=UUID(); cache.invalidate(); update(sleeping ? .sleeping:.preparing)
    }
}
