import Foundation

/// Errors whose `errorDescription` is authored here and may be shown verbatim.
///
/// Anything NOT conforming (notably `URLError`, whose message is produced by the
/// system) is routed through `sanitizeErrorMessage` before reaching stderr or a
/// tool result, so control characters cannot be injected into logs (CWE-117).
protocol TrustedErrorMessage {}

enum ToolError: LocalizedError {
    case invalidParameter(_ message: String)
    case unknownTool(_ name: String)

    var errorDescription: String? {
        switch self {
        case .invalidParameter(let message): return "Invalid parameter: \(message)"
        case .unknownTool(let name): return "Unknown tool: \(name)"
        }
    }
}

extension ToolError: TrustedErrorMessage {}

/// Strip control characters from an untrusted message, replace the API key in it, and bound
/// its length. The order matters: a control character inside the key would hide it from the
/// replacement, and a cut before the replacement could leave the first half of the key.
func sanitizeErrorMessage(_ raw: String, hiding key: String? = nil) -> String {
    let cleaned = raw.unicodeScalars
        .filter { scalar in
            // Keep printable characters and plain spaces; drop C0/C1 and DEL so a
            // crafted message cannot forge log lines or move the terminal cursor.
            !(scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value))
        }
    var text = String(String.UnicodeScalarView(cleaned))
    if let key {
        // An answer that is shown as raw JSON has the key as JSON writes it.
        let escaped = key.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        for form in [escaped.replacingOccurrences(of: "/", with: "\\/"), escaped, key] {
            text = text.replacingOccurrences(of: form, with: "[OMLX_TOKEN]")
        }
    }
    return text.count > 500 ? String(text.prefix(500)) + "…" : text
}

/// Render an error for display, trusting only messages we authored.
func describeForDisplay(_ error: Error) -> String {
    if error is TrustedErrorMessage {
        return error.localizedDescription
    }
    return sanitizeErrorMessage(error.localizedDescription)
}

/// The error of a request whose text came from a file (#47), without any text that oMLX or
/// the system wrote: an answer can quote the request, and the caller is a cloud model.
func withoutServerText(_ error: Error) -> Error {
    switch error {
    case OmlxError.httpError(let status, _):
        return OmlxError.httpError(status: status, message: withheldServerText)
    case OmlxError.redirectRefused:
        return OmlxError.redirectRefused(location: "an address that is not shown")
    case is TrustedErrorMessage:
        return error
    default:
        let system = error as NSError
        return OmlxError.requestFailed("\(system.domain) \(system.code)")
    }
}

private let withheldServerText =
    "the text of the error is not shown, because it can quote the file. The user can look in "
    + "the log of oMLX. If the content is confidential, do not read that log yourself."

/// Serialize a JSON payload with stable key order.
///
/// The `isValidJSONObject` pre-check is not redundant: `JSONSerialization` raises
/// an ObjC exception — uncatchable from Swift, so it takes down the process — when
/// handed a `Date`, a NaN, or a non-string key.
func formatJSON(_ value: Any) throws -> String {
    guard JSONSerialization.isValidJSONObject(value) else {
        throw ToolError.invalidParameter(
            "response payload contains non-JSON-serializable value (developer bug)")
    }
    let data = try JSONSerialization.data(
        withJSONObject: value,
        options: [.prettyPrinted, .sortedKeys]
    )
    guard let string = String(data: data, encoding: .utf8) else {
        throw ToolError.invalidParameter("response payload contained invalid UTF-8 (developer bug)")
    }
    return string
}

func actionResult(_ fields: [String: Any]) throws -> String {
    try formatJSON(fields)
}
