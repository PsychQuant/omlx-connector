import Foundation
import XCTest

@testable import OmlxConnectorMCP

/// Issue #25: the `.mcpb` bundle exposes the base URL as a Claude Desktop setting and
/// passes it in `OMLX_BASE_URL`. What Claude Desktop passes for a setting the user
/// clears has not been observed; if it is an empty string (or the unexpanded template),
/// that must mean "use the default", not "invalid URL".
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

    func testOtherUnexpandedVariablesStillStopAtStartup() {
        // PR #28 verify report, row 3: only the bundle's own placeholder means "unset".
        // Any other `${...}` is a mistake in someone's config and must not silently
        // turn into the default address.
        for raw in ["${OMLX_URL}", "${user_config.base_url", "${user_config.other}", "x${user_config.base_url}"] {
            XCTAssertThrowsError(
                try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": raw]),
                "\(raw) must not fall back to the default")
        }
    }

    func testGateStillRunsOnATrimmedValue() {
        // PR #28 verify report, row 4: trimming happens before the loopback gate, so a
        // pasted remote address with stray whitespace is refused like any other.
        XCTAssertThrowsError(
            try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": " http://192.168.0.10:8000 \n"])
        ) { error in
            guard case OmlxError.nonLoopbackRefused(let host) = error else {
                return XCTFail("expected nonLoopbackRefused, got \(error)")
            }
            XCTAssertEqual(host, "192.168.0.10")
        }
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
        XCTAssertEqual(env["OMLX_BASE_URL"], OmlxConfig.bundlePlaceholder)
        // The bundle does not open the loopback gate on the user's behalf.
        XCTAssertNil(env["OMLX_ALLOW_REMOTE"])
    }

    // spectra-scenario: server-credential / OMLX_TOKEN is not set / the empty field of the bundle
    func testManifestHasAFieldForTheKey() throws {
        let userConfig = try XCTUnwrap(manifest()["user_config"] as? [String: Any])
        let field = try XCTUnwrap(userConfig["api_key"] as? [String: Any])
        XCTAssertEqual(field["type"] as? String, "string")
        XCTAssertEqual(field["sensitive"] as? Bool, true, "stored as a secret, and not shown")
        XCTAssertNotEqual(field["required"] as? Bool, true)
        let server = try XCTUnwrap(manifest()["server"] as? [String: Any])
        let env = try XCTUnwrap((server["mcp_config"] as? [String: Any])?["env"] as? [String: String])
        XCTAssertEqual(env["OMLX_TOKEN"], OmlxConfig.bundleKeyPlaceholder)
        for empty in ["", " ", OmlxConfig.bundleKeyPlaceholder] {
            XCTAssertNil(try OmlxConfig.resolveAuthToken(environment: ["OMLX_TOKEN": empty]), empty)
        }
    }

    func testNoPlatformOverrideOpensTheGateOrDropsTheSetting() throws {
        // PR #28 verify report, row 8: `mcp_config.platform_overrides.<platform>` can carry
        // its own `env`, which replaces the top-level one on that platform. An empty one
        // would therefore drop the base URL setting there.
        let server = try XCTUnwrap(manifest()["server"] as? [String: Any])
        let mcpConfig = try XCTUnwrap(server["mcp_config"] as? [String: Any])
        let overrides = mcpConfig["platform_overrides"] as? [String: Any] ?? [:]
        for (platform, value) in overrides {
            let override = try XCTUnwrap(value as? [String: Any], platform)
            guard let env = override["env"] as? [String: Any] else { continue }
            XCTAssertNil(env["OMLX_ALLOW_REMOTE"], "platform_overrides.\(platform) sets OMLX_ALLOW_REMOTE")
            XCTAssertEqual(
                env["OMLX_BASE_URL"] as? String, OmlxConfig.bundlePlaceholder,
                "platform_overrides.\(platform) drops the base URL setting")
            XCTAssertEqual(env["OMLX_TOKEN"] as? String, OmlxConfig.bundleKeyPlaceholder, platform)
        }
    }
}
