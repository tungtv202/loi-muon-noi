import Foundation

/// Shares in-flight preparation; caches readiness only, never recognition or edited text.
@MainActor final class PreparationCache<Key:Hashable,Value> {
    private struct Ready { let value:Value; let expires:TimeInterval }
    private struct Flight { let id:UUID; let task:Task<Value,Error> }
    private var ready:[Key:Ready]=[:]
    private var flights:[Key:Flight]=[:]
    private let now:()->TimeInterval
    init(now:@escaping ()->TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now=now }

    func value(for key:Key,ttl:TimeInterval,load:@escaping @MainActor () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        if let entry=ready[key],entry.expires>now() { return entry.value }
        let flight:Flight
        if let existing=flights[key] { flight=existing }
        else {
            flight=Flight(id:UUID(),task:Task { try await load() })
            flights[key]=flight
        }
        do {
            let value=try await flight.task.value
            if flights[key]?.id == flight.id {
                ready[key]=Ready(value:value,expires:now()+ttl); flights[key]=nil
            }
            // Cancelling a dictation must not cancel a shared launch warm-up.
            try Task.checkCancellation()
            return value
        } catch {
            if flights[key]?.id == flight.id { flights[key]=nil }
            throw error
        }
    }
    func invalidate() {
        ready.removeAll()
        flights.values.forEach { $0.task.cancel() }; flights.removeAll()
    }
}

struct GatewayIdentity:Hashable {
    let endpoint:String
    let instance:String
    let key:String
}
struct WarmIdentity:Hashable {
    let gateway:GatewayIdentity
    let role:String
    let model:String
}
