import OmlxConnectorCore
import XCTest

@testable import OmlxClaude
@testable import OmlxConnectorMCP

/// What a request makes of an address, an empty answer and a cancelled call.
final class RequestTests: XCTestCase {

    private func failure(_ server: FakeHTTPServer) async -> String {
        let client = OmlxClient(baseURL: URL(string: "http://127.0.0.1:\(server.port)")!, timeout: 5)
        do {
            _ = try await client.listModels()
            return "no error"
        } catch { return describeForDisplay(error) }
    }

    // spectra-scenario: server-requests / The address has a path / which paths are accepted
    func testAPathInTheAddressIsRefusedInsteadOfDropped() throws {
        func url(_ address: String) throws -> URL {
            try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": address])
        }
        for address in ["http://127.0.0.1:1", "http://127.0.0.1:1/", "http://127.0.0.1:1/v1", "http://127.0.0.1:1/v1/"] {
            XCTAssertNoThrow(try url(address), address)
        }
        for address in ["http://127.0.0.1:1/omlx/", "http://127.0.0.1:1/hunter2", "http://127.0.0.1:1/v1/models",
                        "http://127.0.0.1:1/%76%31", "http://127.0.0.1:1//"] {
            XCTAssertThrowsError(try url(address), address) {
                let text = describeForDisplay($0)
                XCTAssertTrue(text.contains("has a path") && text.contains("http://127.0.0.1:1"), text)
                XCTAssertFalse(text.contains("hunter2"), text)
            }
        }
    }

    // spectra-scenario: server-requests / oMLX answers with an error / an answer without text
    func testAnErrorWithoutTextSaysSo() async throws {
        for body in ["", " \r\n", "\n"] {
            let server = try FakeHTTPServer { _ in .init(status: 500, body: body) }
            defer { server.stop() }
            let text = await failure(server)
            XCTAssertTrue(text.contains("500") && text.contains("no response body"), "\(body): \(text)")
        }
        let coded = try FakeHTTPServer { _ in .init(status: 500, body: #"{"error":{"message":"","code":"model_not_found"}}"#) }
        defer { coded.stop() }
        let text = await failure(coded)
        XCTAssertTrue(text.contains("model_not_found"), text)

        // Not UTF-8: shown as far as it can be read.
        let client = OmlxClient(baseURL: URL(string: "http://127.0.0.1:1")!, timeout: 5)
        let readable = await client.errorText(of: Data([0x62, 0x61, 0x64, 0xFF, 0x21]))
        XCTAssertEqual(readable, "bad\u{FFFD}!")
    }

    // spectra-scenario: server-requests / The system reports nothing / neither an answer nor an error
    func testNeitherAnAnswerNorAnErrorIsAnError() {
        // The system did report this after a redirect, and `URLSession.data(for:)` ends the program then.
        guard case .failure(let none) = URLSession.outcome(nil, nil, nil), none is NoAnswer else {
            return XCTFail("has to be an error")
        }
        guard case .failure(let error) = URLSession.outcome(nil, nil, URLError(.timedOut)) else { return XCTFail("timeout") }
        XCTAssertEqual((error as? URLError)?.code, .timedOut)
        let response = URLResponse()
        guard case .success(let (data, _)) = URLSession.outcome(nil, response, nil) else { return XCTFail("no data") }
        XCTAssertTrue(data.isEmpty)
    }

    func testACancelledCallEndsTheRequest() async throws {
        let server = try FakeHTTPServer { _ in
            Thread.sleep(forTimeInterval: 2)
            return .init(status: 200, body: #"{"models":[]}"#)
        }
        defer { server.stop() }
        let client = OmlxClient(baseURL: URL(string: "http://127.0.0.1:\(server.port)")!, timeout: 30)
        let start = Date()
        let call = Task { try await client.listModels() }
        while server.received.isEmpty, Date().timeIntervalSince(start) < 5 { try await Task.sleep(nanoseconds: 10_000_000) }
        let cancelled = Date()
        call.cancel()
        let result = await call.result
        XCTAssertLessThan(Date().timeIntervalSince(cancelled), 1.5)
        guard case .failure = result else { return XCTFail("a cancelled call has to fail") }

        let early = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await client.listModels(); return false } catch { return true }
        }
        let ended = await early.value
        XCTAssertTrue(ended, "cancelled before the request")
    }

    // spectra-scenario: server-requests / No server answers / the advice for a forwarded port
    // spectra-scenario: server-requests / The host is another machine / the advice for a machine of the user
    func testTheMessagesNameTheForward() {
        let launcher = LaunchError.nonLoopbackRefused(host: "gpu.lan", url: "http://gpu.lan:8000").errorDescription ?? ""
        XCTAssertTrue(launcher.contains("over SSH") && launcher.contains("travel unencrypted"), launcher)
        let unreachable = OmlxError.serverUnreachable(baseURL: "http://127.0.0.1:18000").errorDescription ?? ""
        XCTAssertTrue(unreachable.contains("SSH forward") && unreachable.contains("oMLX base URL"), unreachable)
        let remote = OmlxError.nonLoopbackRefused(host: "gpu.lan").errorDescription ?? ""
        XCTAssertTrue(remote.contains("over SSH") && remote.contains("Using an oMLX on another Mac you own"), remote)
    }
}
