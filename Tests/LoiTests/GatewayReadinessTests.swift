import XCTest
@testable import Loi

final class GatewayReadinessTests:XCTestCase {
    @MainActor func testLaunchAndShortcutSharePreparationThenBackgroundRefreshes() async throws {
        var now=0.0,calls=0
        let readiness=GatewayReadiness(now:{ now }),identity=PreparationIdentity(Configuration())
        let load: @MainActor () async throws -> Void = { calls += 1; await Task.yield() }
        async let launch:Void=readiness.ensure(identity,load:load)
        async let shortcut:Void=readiness.ensure(identity,load:load)
        try await launch; try await shortcut
        XCTAssertEqual(calls,1); XCTAssertEqual(readiness.state,.ready)
        now=9
        try await readiness.ensure(identity,load:load)
        XCTAssertEqual(calls,1)
        now=15
        try await readiness.ensure(identity,load:load)
        XCTAssertEqual(calls,2); XCTAssertEqual(readiness.completedChecks,2)
    }
    @MainActor func testReachableGatewayWithUnavailableInferenceIsNeverOffline() async throws {
        let readiness=GatewayReadiness(),identity=PreparationIdentity(Configuration())
        for state in [GatewayReadyState.gpuUnavailable,.modelUnavailable] {
            do {
                try await readiness.ensure(identity) {
                    throw GatewayPreparationFailure(state:state,message:"test")
                }
                XCTFail("Expected preparation failure")
            } catch {}
            XCTAssertEqual(readiness.state,state)
        }
        try await readiness.ensure(identity) {}
        XCTAssertEqual(readiness.state,.ready)
        readiness.invalidate()
        do {
            try await readiness.ensure(identity) { throw URLError(.cannotConnectToHost) }
            XCTFail("Expected transport failure")
        } catch {}
        XCTAssertEqual(readiness.state,.offline)
    }
    @MainActor func testOfflineRecoversAndSleepForcesNewPreparation() async throws {
        let readiness=GatewayReadiness(),identity=PreparationIdentity(Configuration())
        do { try await readiness.ensure(identity) { throw APIError.message("offline") }; XCTFail("Expected failure") } catch {}
        XCTAssertEqual(readiness.state,.offline)
        try await readiness.ensure(identity) {}
        XCTAssertEqual(readiness.state,.ready)
        readiness.invalidate(sleeping:true)
        XCTAssertEqual(readiness.state,.sleeping)
        var reloaded=false
        try await readiness.ensure(identity) { reloaded=true }
        XCTAssertTrue(reloaded); XCTAssertEqual(readiness.state,.ready)
    }
    @MainActor func testChangingModelCannotReuseReadyConfiguration() async throws {
        let readiness=GatewayReadiness()
        var config=Configuration(),calls=0
        try await readiness.ensure(PreparationIdentity(config)) { calls += 1 }
        config.textModel="another-local-model"
        try await readiness.ensure(PreparationIdentity(config)) { calls += 1 }
        XCTAssertEqual(calls,2)
        config.polish=false
        try await readiness.ensure(PreparationIdentity(config)) { calls += 1 }
        XCTAssertEqual(calls,3)
    }
    @MainActor func testLateLoadCannotMarkSleepingAppReady() async throws {
        let readiness=GatewayReadiness(),identity=PreparationIdentity(Configuration())
        let task=Task {
            try await readiness.ensure(identity) {
                readiness.invalidate(sleeping:true)
            }
        }
        do { try await task.value; XCTFail("Stale readiness must be rejected") } catch is CancellationError {} catch { XCTFail("Unexpected error") }
        XCTAssertEqual(readiness.state,.sleeping)
        XCTAssertEqual(readiness.completedChecks,0)
    }
}
