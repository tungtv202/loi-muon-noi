import XCTest
@testable import Loi

final class CommunityConfigurationTests:XCTestCase {
    func testFreshInstallHasNoHostVocabularyOrAutomaticSSH() throws {
        let config=Configuration()
        XCTAssertFalse(config.manageTunnel)
        XCTAssertTrue(config.effectiveSSHHost.isEmpty)
        XCTAssertEqual(config.effectiveMeetingVocabulary,"")
        XCTAssertEqual(config.asrModel,"large-v3")
        XCTAssertTrue(LocalStore().root.lastPathComponent == "LoiCommunity")
        XCTAssertThrowsError(try GatewaySSH.tokenArguments(config))
    }
    func testConfiguredSSHRoundTripsAndInvalidatesReadiness() throws {
        var config=Configuration();let original=PreparationIdentity(config)
        config.manageTunnel=true;config.sshHost="reader@speech-server";config.gatewayURL="http://127.0.0.1:19999/v1"
        let saved=try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config))
        XCTAssertEqual(saved,config)
        XCTAssertNotEqual(PreparationIdentity(config),original)
        let arguments=try GatewaySSH.tunnelArguments(saved)
        XCTAssertEqual(Array(arguments.suffix(2)),["--","reader@speech-server"])
        XCTAssertTrue(arguments.contains("127.0.0.1:19999:127.0.0.1:18910"))
        XCTAssertEqual(try GatewaySSH.tokenArguments(saved).last,"cat ~/.config/loi-community/gateway-token")
        config.sshHost="different-server"
        XCTAssertNotEqual(PreparationIdentity(saved),PreparationIdentity(config))
    }
    func testMissingLegacySSHFieldRemainsUnset() throws {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(Configuration())) as? [String:Any])
        object.removeValue(forKey:"sshHost")
        let config=try JSONDecoder().decode(Configuration.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertEqual(config.effectiveSSHHost,"")
    }
    func testHostCannotInjectOptionsOrCommandsAndTunnelStaysLoopback() {
        var config=Configuration();config.manageTunnel=true
        for host in ["", "-oProxyCommand=id", "server;id", "server\nother", "server $(id)", "server/path"] {
            config.sshHost=host
            XCTAssertThrowsError(try GatewaySSH.tunnelArguments(config))
        }
        config.sshHost="speech-server"
        for url in ["http://example.com:18910/v1","https://127.0.0.1:18910/v1","http://127.0.0.1/v1","http://127.0.0.1:18910/other","http://reader@127.0.0.1:18910/v1"] {
            config.gatewayURL=url
            XCTAssertThrowsError(try GatewaySSH.tunnelArguments(config))
        }
    }
    func testCredentialsQueriesAndFragmentsCannotEnterEndpointURLs() throws {
        for url in ["https://reader@speech-server/v1","https://example.com/v1?token=value","https://example.com/v1#secret"] {
            XCTAssertThrowsError(try ModelAPI.endpoint(url,"health"))
        }
        XCTAssertEqual(try ModelAPI.endpoint("https://speech.example.org/v1","health").absoluteString,"https://speech.example.org/v1/health")
    }
}
