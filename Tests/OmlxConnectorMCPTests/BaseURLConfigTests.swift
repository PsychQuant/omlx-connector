import Foundation
import XCTest

@testable import OmlxConnectorMCP

/// Issue #25: the `.mcpb` bundle exposes the base URL as a Claude Desktop setting and
/// passes it in `OMLX_BASE_URL`. A setting the user clears arrives as an empty string,
/// which must mean "use the default", not "invalid URL".
final class BaseURLConfigTests: XCTestCase {

    func testEmptyBaseURLFallsBackToDefault() throws {
        let url = try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": ""])
        XCTAssertEqual(url.absoluteString, OmlxConfig.defaultBaseURL)
    }

    func testBlankBaseURLFallsBackToDefault() throws {
        let url = try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": "  \n"])
        XCTAssertEqual(url.absoluteString, OmlxConfig.defaultBaseURL)
    }

    func testForwardedLoopbackPortIsUsed() throws {
        // The case the setting exists for: an SSH forward on another local port.
        let url = try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": "http://127.0.0.1:18000"])
        XCTAssertEqual(url.port, 18000)
    }

    func testSurroundingWhitespaceIsTrimmed() throws {
        // A value pasted into the setting with stray spaces or a newline.
        let url = try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": " http://127.0.0.1:18000 \n"])
        XCTAssertEqual(url.absoluteString, "http://127.0.0.1:18000")
        XCTAssertEqual(url.port, 18000)
    }

    func testUnexpandedPlaceholderFallsBackToDefault() throws {
        // If a host passes the manifest's template through instead of "" for a cleared field.
        let url = try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": "${user_config.base_url}"])
        XCTAssertEqual(url.absoluteString, OmlxConfig.defaultBaseURL)
    }
}

/// The bundle's manifest maps a `user_config` base URL into the server's environment.
final class MCPBManifestUserConfigTests: XCTestCase {

    private func manifest() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // OmlxConnectorMCPTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
        let data = try Data(contentsOf: root.appendingPathComponent("mcpb/manifest.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testManifestDeclaresBaseURLSettingWithTheDefault() throws {
        let userConfig = try XCTUnwrap(manifest()["user_config"] as? [String: Any])
        let baseURL = try XCTUnwrap(userConfig["base_url"] as? [String: Any])
        XCTAssertEqual(baseURL["type"] as? String, "string")
        XCTAssertEqual(baseURL["default"] as? String, OmlxConfig.defaultBaseURL)
        XCTAssertNotEqual(baseURL["required"] as? Bool, true)
        XCTAssertNotNil(baseURL["title"] as? String)
    }

    func testManifestMapsTheSettingToOmlxBaseURL() throws {
        let server = try XCTUnwrap(manifest()["server"] as? [String: Any])
        let mcpConfig = try XCTUnwrap(server["mcp_config"] as? [String: Any])
        let env = try XCTUnwrap(mcpConfig["env"] as? [String: String])
        XCTAssertEqual(env["OMLX_BASE_URL"], "${user_config.base_url}")
        // The bundle does not open the loopback gate on the user's behalf.
        XCTAssertNil(env["OMLX_ALLOW_REMOTE"])
    }
}
