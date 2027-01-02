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
        text = text.replacingOccurrences(
            of: patternForKey(key), with: "[API key]", options: .regularExpression)
    }
    return text.count > 500 ? String(text.prefix(500)) + "…" : text
}

/// Finds the key as it is and as raw JSON can write it: any character as `\\u0041`, some with a
/// backslash before them, and up to eight control characters in between, which are written out
/// there. A regular expression compares code units, so a combining mark after the key does not
/// hide it. No text may fit the pattern in two ways: with a key that begins with `n`, the many
/// readings of a long run of `\\n` took minutes. Hence the possessive `+`, and the backslash only
/// where JSON writes one.
private func patternForKey(_ key: String) -> String {
    let writtenControl = #"(?:\\(?:[bfnrt]|u00(?:[0189][0-9A-Fa-f]|7[Ff]))){0,8}+"#
    let asJSON = key.unicodeScalars.map { scalar in
        let hex = String(format: "%04x", scalar.value).map { digit in
            digit.isLetter ? "[\(digit)\(digit.uppercased())]" : String(digit)
        }.joined()
        let plain = NSRegularExpression.escapedPattern(for: String(scalar))
        let backslash = #""\/"#.unicodeScalars.contains(scalar) ? #"\\?"# : ""
        return #"(?:\\u\#(hex)|\#(backslash)\#(plain))"#
    }.joined(separator: writtenControl)
    // As it is, first: a key with `\r` in it would lose that to the control characters.
    return "\(NSRegularExpression.escapedPattern(for: key))|\(asJSON)"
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


/// Strip C0, DEL and C1 from a string the SERVER authored before it reaches a terminal.
/// `--ping` prints model ids the server reported; a reply carrying `\u{1B}[2K` or a raw
/// `\n` could erase or forge a line of the harness's own banner. The eval harness filters
/// the banner too, but cannot tell a structural newline from an injected one — only the
/// point that prints the id can. Same convention as `TrustedErrorMessage`: text we did not
/// author is not trusted into output as-is.
func sanitizedForTerminal(_ text: String) -> String {
    String(text.unicodeScalars.map { scalar -> Character in
        let v = scalar.value
        let isControl = v < 0x20 || (v >= 0x7F && v <= 0x9F)
        return isControl ? "\u{FFFD}" : Character(scalar)
    })
}
