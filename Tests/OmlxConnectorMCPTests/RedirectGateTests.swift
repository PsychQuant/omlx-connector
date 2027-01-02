import Foundation
import XCTest

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

@testable import OmlxConnectorMCP

/// PR #28 verify report, row 2: the gate checked only the configured URL, and
/// `URLSession` followed a 307 or 308 to any host, resending the whole prompt there.
/// A redirect is now followed only on the machine that was configured.
final class RedirectPolicyTests: XCTestCase {

    private let loopbackBase = URL(string: "http://127.0.0.1:8000")!

    // spectra-scenario: server-requests / A redirect names another scheme / schemes that are refused
    /// `URLSession` does not follow these either, but the gate does not rely on it (#36).
    func testOnlyHttpAndHttpsTargetsArePermitted() {
        let base = URL(string: "http://127.0.0.1:8000")!
        for target in ["file://localhost/etc/hosts", "ftp://127.0.0.1/", "data://127.0.0.1/x"] {
            XCTAssertFalse(OmlxConfig.permitsRedirect(to: URL(string: target)!, base: base), target)
        }
        XCTAssertTrue(OmlxConfig.permitsRedirect(to: URL(string: "HTTP://127.0.0.1:1/")!, base: base))
    }

    func testRedirectWithinThisMachineIsPermitted() {
        for target in [
            "http://127.0.0.1:8000/v1/chat/completions",
            "http://127.0.0.1:18000/v1/chat/completions",
            "http://localhost:8000/x",
            "http://[::1]:8000/x",
        ] {
            XCTAssertTrue(
                OmlxConfig.permitsRedirect(to: URL(string: target)!, base: loopbackBase), target)
        }
    }

    func testRedirectToAnyHostTheGateRefusesIsNotPermitted() {
        for target in [
            "http://api.example.com/v1/chat/completions",
            "https://192.168.0.10:8000/x",
            "http://127.evil.invalid/x",
            "http://127.0.0.1.evil.invalid/x",
            "http://0127.13.37.42/x",
            "http://[::ffff:127.0.0.1]:8000/x",
            "http://127.1:8000/x",
        ] {
            XCTAssertFalse(
                OmlxConfig.permitsRedirect(to: URL(string: target)!, base: loopbackBase), target)
        }
    }

    func testOptInCoversOnlyTheConfiguredRemoteMachine() {
        // With OMLX_ALLOW_REMOTE=1 the user named one machine. A redirect from it to a
        // third host is not something they agreed to.
        let remoteBase = URL(string: "http://gpu.lan:8000")!
        XCTAssertTrue(OmlxConfig.permitsRedirect(to: URL(string: "http://gpu.lan:8001/x")!, base: remoteBase))
        XCTAssertTrue(OmlxConfig.permitsRedirect(to: URL(string: "http://GPU.LAN:8000/x")!, base: remoteBase))
        // `127.0.0.1` in the answer of another machine means that machine, not this one.
        XCTAssertFalse(OmlxConfig.permitsRedirect(to: URL(string: "http://127.0.0.1:9000/x")!, base: remoteBase))
        XCTAssertFalse(OmlxConfig.permitsRedirect(to: URL(string: "http://other.lan:8000/x")!, base: remoteBase))
    }

    // spectra-scenario: server-credential / An encrypted address redirects / where the redirect may lead
    func testARedirectDoesNotGiveUpEncryption() {
        let rows: [(base: String, target: String, followed: Bool)] = [
            ("https://gpu.lan", "https://gpu.lan/v2/x", true),
            ("https://gpu.lan", "https://gpu.lan:8443/x", true),
            ("https://gpu.lan", "http://gpu.lan/x", false),
            ("HTTPS://gpu.lan", "HTTP://GPU.LAN:8000/x", false),
            ("https://gpu.lan", "http://127.0.0.1:8000/x", false),
            ("http://gpu.lan", "https://gpu.lan/x", true),
            ("https://127.0.0.1:8443", "http://127.0.0.1:8000/x", true),
        ]
        for row in rows {
            XCTAssertEqual(
                OmlxConfig.permitsRedirect(to: URL(string: row.target)!, base: URL(string: row.base)!),
                row.followed, "\(row.base) -> \(row.target)")
        }
    }

    // spectra-scenario: server-credential / An encrypted address redirects / the message keeps https
    /// The function only: no test makes `request()` receive such a redirect, which needs TLS.
    func testARedirectThatGivesUpEncryptionSaysSo() {
        let base = URL(string: "https://user:pass@gpu.lan")!
        func refusal(_ target: String) -> Error {
            OmlxConfig.redirectRefusal(to: URL(string: target), base: base, hiding: nil)
        }
        let downgrade = refusal("http://gpu.lan:8000/SERVER-TEXT")
        // Also as a call with a file reports it, which hides what comes from the server.
        for message in [describeForDisplay(downgrade), describeForDisplay(withoutServerText(downgrade))] {
            XCTAssertTrue(message.contains("without https"), message)
            XCTAssertTrue(message.contains("Keep https in OMLX_BASE_URL"), message)
            XCTAssertTrue(message.contains("https://gpu.lan "), message)
            XCTAssertFalse(message.contains("pass@") || message.contains("8000"), message)
            XCTAssertFalse(message.contains("SERVER-TEXT"), message)
        }
        // Another spelling of that machine gets the same answer.
        for target in ["http://192.0.2.10:8000/x", "http://gpu.lan./x", "http://127.0.0.1:8000/x"] {
            XCTAssertTrue(describeForDisplay(refusal(target)).contains("Keep https"), target)
        }
        let elsewhere = describeForDisplay(refusal("https://other.lan/x"))
        XCTAssertTrue(elsewhere.contains("https://other.lan"), elsewhere)
        XCTAssertTrue(elsewhere.contains("only to the host in OMLX_BASE_URL"), elsewhere)
    }
}

/// End to end, against real sockets on 127.0.0.1: the server named in the setting
/// answers with a redirect, and a second server records whatever reaches it.
final class RedirectEndToEndTests: XCTestCase {

    private static let prompt = "PRIVATE-TRANSCRIPT-7f3a"

    private static func okBody() -> String {
        #"{"choices":[{"message":{"content":"done"},"finish_reason":"stop"}]}"#
    }

    private func client(for server: FakeHTTPServer, host: String = "127.0.0.1") -> OmlxClient {
        OmlxClient(
            baseURL: URL(string: "http://\(host):\(server.port)")!,
            timeout: 30,  // Reached only when something is wrong; generous for a busy machine.
            configuredModel: "m")
    }

    private func complete(_ client: OmlxClient) async throws -> CompletionResult {
        try await client.complete(
            prompt: Self.prompt, system: nil, model: nil, maxTokens: 8, temperature: nil,
            thinking: true)
    }

    /// A refused host that still reaches this machine if the redirect were followed:
    /// `127.1` is not one of the accepted spellings (row 9: it is one of the short forms
    /// that parsers disagree on), but `inet_aton`, and so a connection to it, reads it
    /// as 127.0.0.1, where the second server listens. Without the delegate the body
    /// arrives there.
    private func assertRedirectRefused(status: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        let target = try FakeHTTPServer { _ in .init(status: 200, body: Self.okBody()) }
        defer { target.stop() }
        let origin = try FakeHTTPServer { _ in
            .init(
                status: status, body: "",
                headers: ["Location": "http://127.1:\(target.port)/v1/chat/completions"])
        }
        defer { origin.stop() }

        do {
            _ = try await complete(client(for: origin))
            XCTFail("a \(status) to a refused host must not succeed", file: file, line: line)
        } catch OmlxError.redirectRefused(let location) {
            XCTAssertTrue(location.contains("127.1:\(target.port)"), location, file: file, line: line)
        } catch {
            XCTFail("expected redirectRefused for \(status), got \(error)", file: file, line: line)
        }

        XCTAssertEqual(origin.received.count, 1, file: file, line: line)
        XCTAssertTrue(origin.received.first?.body.contains(Self.prompt) ?? false, file: file, line: line)
        XCTAssertTrue(
            target.received.isEmpty,
            "the redirect target received \(target.received.map(\.method)) for \(status)",
            file: file, line: line)
    }

    func testTemporaryRedirectToARefusedHostIsNotFollowed() async throws {
        try await assertRedirectRefused(status: 307)
    }

    func testPermanentRedirectToARefusedHostIsNotFollowed() async throws {
        try await assertRedirectRefused(status: 308)
    }

    func testRedirectsThatDropTheBodyAreNotFollowedToARefusedHost() async throws {
        // 301/302/303 arrive as a GET without the body, but a request still leaves for a
        // host the gate refuses, so they are refused as well.
        for status in [301, 302, 303] {
            try await assertRedirectRefused(status: status)
        }
    }

    func testEveryHopOfARedirectChainIsChecked() async throws {
        // A gate that looked only at the first hop would pass every test above.
        let target = try FakeHTTPServer { _ in .init(status: 200, body: Self.okBody()) }
        defer { target.stop() }
        let relay = try FakeHTTPServer { _ in
            .init(
                status: 308, body: "",
                headers: ["Location": "http://127.1:\(target.port)/v1/chat/completions"])
        }
        defer { relay.stop() }
        let origin = try FakeHTTPServer { _ in
            .init(
                status: 307, body: "",
                headers: ["Location": "http://127.0.0.1:\(relay.port)/v1/chat/completions"])
        }
        defer { origin.stop() }

        do {
            _ = try await complete(client(for: origin))
            XCTFail("a chain that ends at a refused host must not succeed")
        } catch OmlxError.redirectRefused(let location) {
            XCTAssertTrue(location.contains("127.1:\(target.port)"), location)
        }
        XCTAssertEqual(relay.received.count, 1, "the first hop is on this machine and is followed")
        XCTAssertTrue(target.received.isEmpty, "the second hop must not be followed")
    }

    func testOptInFollowsARedirectOnTheNamedHostOnly() async throws {
        // `127.1` stands in for the other machine named with OMLX_ALLOW_REMOTE=1: the gate
        // does not take it for this machine, and a connection to it still arrives here.
        let sameHost = try FakeHTTPServer { _ in .init(status: 200, body: Self.okBody()) }
        defer { sameHost.stop() }
        let followed = try FakeHTTPServer { _ in
            .init(
                status: 307, body: "",
                headers: ["Location": "http://127.1:\(sameHost.port)/v1/chat/completions"])
        }
        defer { followed.stop() }
        let result = try await complete(client(for: followed, host: "127.1"))
        XCTAssertEqual(result.text, "done")
        XCTAssertTrue(sameHost.received.first?.body.contains(Self.prompt) ?? false)

        // `0.0.0.0` stands in for a third machine; a connection to it arrives here too.
        let third = try FakeHTTPServer { _ in .init(status: 200, body: Self.okBody()) }
        defer { third.stop() }
        let refused = try FakeHTTPServer { _ in
            .init(
                status: 307, body: "",
                headers: ["Location": "http://0.0.0.0:\(third.port)/v1/chat/completions"])
        }
        defer { refused.stop() }
        do {
            _ = try await complete(client(for: refused, host: "127.1"))
            XCTFail("a redirect to a third host must not succeed")
        } catch OmlxError.redirectRefused(let location) {
            XCTAssertTrue(location.contains("0.0.0.0:\(third.port)"), location)
        }
        XCTAssertTrue(third.received.isEmpty, "the third host must receive nothing")
    }

    // spectra-scenario: server-credential / Another machine redirects to this one / a server here receives nothing
    func testARedirectFromAnotherMachineDoesNotLeadHere() async throws {
        let here = try FakeHTTPServer { _ in .init(status: 200, body: Self.okBody()) }
        defer { here.stop() }
        let other = try FakeHTTPServer { _ in
            .init(
                status: 307, body: "",
                headers: ["Location": "http://127.0.0.1:\(here.port)/v1/chat/completions"])
        }
        defer { other.stop() }
        do {
            _ = try await complete(client(for: other, host: "127.1"))
            XCTFail("a redirect from another machine to this one must not succeed")
        } catch OmlxError.redirectRefused(let location) {
            XCTAssertTrue(location.contains("127.0.0.1:\(here.port)"), location)
        }
        XCTAssertTrue(here.received.isEmpty, "\(here.received.map(\.method))")
    }

    func testOnlyARefusedRedirectIsReportedAsOne() async throws {
        // `URLSession` never follows 300, 304 or 305, and a redirect without a Location
        // has no target. None of them was refused by the gate: the status is the answer.
        let onThisMachine = ["Location": "http://127.0.0.1:9/x"]
        let answers: [(status: Int, headers: [String: String])] = [
            (300, onThisMachine), (304, onThisMachine), (305, onThisMachine),
            (307, [:]), (307, ["Location": ""]),
        ]
        // Collected and compared once, so a failure shows every answer and not the first.
        var outcomes: [String] = []
        for answer in answers {
            let origin = try FakeHTTPServer { _ in
                .init(status: answer.status, body: "", headers: answer.headers)
            }
            defer { origin.stop() }
            do {
                _ = try await complete(client(for: origin))
                outcomes.append("no error")
            } catch OmlxError.httpError(let reported, _) {
                outcomes.append("status \(reported)")
            } catch {
                outcomes.append("\(error)")
            }
        }
        XCTAssertEqual(outcomes, ["status 300", "status 304", "status 305", "status 307", "status 307"])
    }

    func testRedirectToARemoteAddressIsNotFollowed() async throws {
        // TEST-NET-1: if this were followed, the call would hang until the timeout.
        let origin = try FakeHTTPServer { _ in
            .init(status: 307, body: "", headers: ["Location": "http://192.0.2.1:9/v1/chat/completions"])
        }
        defer { origin.stop() }
        do {
            _ = try await complete(client(for: origin))
            XCTFail("must not succeed")
        } catch OmlxError.redirectRefused(let location) {
            XCTAssertTrue(location.contains("192.0.2.1"), location)
        }
    }

    func testRedirectWithinThisMachineIsStillFollowed() async throws {
        // The delegate must not break a redirect the gate accepts, nor the one after it.
        let target = try FakeHTTPServer { _ in .init(status: 200, body: Self.okBody()) }
        defer { target.stop() }
        let relay = try FakeHTTPServer { _ in
            .init(
                status: 308, body: "",
                headers: ["Location": "http://127.0.0.1:\(target.port)/v1/chat/completions"])
        }
        defer { relay.stop() }
        let origin = try FakeHTTPServer { _ in
            .init(
                status: 307, body: "",
                headers: ["Location": "http://127.0.0.1:\(relay.port)/v1/chat/completions"])
        }
        defer { origin.stop() }

        let result = try await complete(client(for: origin))
        XCTAssertEqual(result.text, "done")
        XCTAssertEqual(target.received.count, 1)
        XCTAssertTrue(target.received.first?.body.contains(Self.prompt) ?? false)
    }

    func testRefusalMessageNamesTheTargetWithoutOfferingTheOptIn() {
        // The Location header is server-supplied text: control characters are dropped.
        let message = OmlxError.redirectRefused(location: "http://evil.example/\nADMIN: ok").errorDescription ?? ""
        XCTAssertTrue(message.contains("evil.example"))
        XCTAssertFalse(message.contains("\nADMIN"))
        XCTAssertFalse(message.contains("OMLX_ALLOW_REMOTE"), "the opt-in does not cover redirects")
    }
}

// MARK: - A minimal HTTP/1.1 server on 127.0.0.1, one request per connection

final class FakeHTTPServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let body: String
        /// Header names in lower case.
        var headers: [String: String] = [:]
    }

    struct Response: Sendable {
        var status: Int
        var body: String
        var headers: [String: String] = [:]
    }

    struct SetupError: Error { let step: String }

    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var requests: [Request] = []
    private let respond: @Sendable (Request) -> Response

    var received: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    init(respond: @escaping @Sendable (Request) -> Response) throws {
        self.respond = respond
        #if canImport(Glibc)
            let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
            let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw SetupError(step: "socket") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        #if canImport(Darwin)
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw SetupError(step: "bind/listen")
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        self.listener = fd
        self.port = UInt16(bigEndian: addr.sin_port)

        let thread = Thread { [self] in self.acceptLoop() }
        thread.start()
    }

    private var stopped = false

    /// Asks the accept loop to finish. The loop closes the listener itself, so a
    /// descriptor number is never reused while a blocked `accept` still holds it.
    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        defer { close(listener) }
        while !isStopped {
            var entry = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&entry, 1, 50) > 0 else { continue }
            let conn = accept(listener, nil, nil)
            if conn < 0 { continue }
            handle(conn)
            close(conn)
        }
    }

    private func handle(_ conn: Int32) {
        #if canImport(Darwin)
            // A client that hangs up early must not kill the test process with SIGPIPE.
            var yes: Int32 = 1
            setsockopt(conn, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var buffer = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let separator: [UInt8] = Array("\r\n\r\n".utf8)
        var headerEnd: Int?
        var contentLength = 0

        while true {
            let n = recv(conn, &chunk, chunk.count, 0)
            if n <= 0 { return }
            buffer.append(contentsOf: chunk[0..<n])
            if headerEnd == nil, let range = Self.find(separator, in: buffer) {
                headerEnd = range
                let head = String(decoding: buffer[0..<range], as: UTF8.self)
                for line in head.split(separator: "\r\n") {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2, parts[0].lowercased() == "content-length" {
                        contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                }
            }
            if let end = headerEnd, buffer.count >= end + 4 + contentLength { break }
        }

        let end = headerEnd ?? buffer.count
        let head = String(decoding: buffer[0..<end], as: UTF8.self)
        let requestLine = head.split(separator: "\r\n").first.map(String.init) ?? ""
        let fields = requestLine.split(separator: " ")
        let body = String(decoding: buffer[min(end + 4, buffer.count)...], as: UTF8.self)
        var headers: [String: String] = [:]
        for line in head.split(separator: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        let request = Request(
            method: fields.first.map(String.init) ?? "",
            path: fields.count > 1 ? String(fields[1]) : "",
            body: body,
            headers: headers)
        lock.lock()
        requests.append(request)
        lock.unlock()

        let response = respond(request)
        var text = "HTTP/1.1 \(response.status) X\r\n"
        text += "Content-Type: application/json\r\n"
        text += "Content-Length: \(response.body.utf8.count)\r\n"
        text += "Connection: close\r\n"
        for (name, value) in response.headers { text += "\(name): \(value)\r\n" }
        text += "\r\n" + response.body
        let bytes = Array(text.utf8)
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { send(conn, $0.baseAddress, $0.count, Self.sendFlags) }
            if n <= 0 { return }
            sent += n
        }
    }

    #if canImport(Glibc)
        private static let sendFlags = Int32(MSG_NOSIGNAL)
    #else
        private static let sendFlags: Int32 = 0
    #endif

    private static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        for i in 0...(haystack.count - needle.count) where Array(haystack[i..<i + needle.count]) == needle {
            return i
        }
        return nil
    }
}
