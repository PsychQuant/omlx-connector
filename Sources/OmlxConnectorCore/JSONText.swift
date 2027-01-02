import Foundation

/// Where JSON parsers read one text differently, so that a caller can refuse it.
public enum JSONText {

    /// A comma before a closing bracket: JSONSerialization lets it pass, and neither JSON.parse
    /// nor Python's json does.
    public static func hasTrailingComma(_ text: String) -> Bool {
        text.replacingOccurrences(of: #""(\\.|[^"\\])*""#, with: "0", options: .regularExpression)
            .range(of: #",\s*[}\]]"#, options: .regularExpression) != nil
    }

    /// Object keys that appear more than once in the same JSON object, decoded.
    ///
    /// `JSONSerialization` keeps the **first** of two equal keys; JavaScript's `JSON.parse`,
    /// which Claude Code uses, keeps the **last**. Measured in round 7: a forwarded file with two
    /// `ANTHROPIC_BASE_URL`s was judged loopback here and connected remote there. Keys are
    /// decoded before comparison, so `"ANTHROPIC_BASE_URL"` is the same key.
    public static func duplicateKeys(in text: String) -> [String] {
        struct Container { var isObject: Bool; var keys: Set<String> }
        var stack: [Container] = []
        var duplicates = Set<String>()
        var expectingKey = false
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            switch scalars[index] {
            case "{":
                stack.append(Container(isObject: true, keys: []))
                expectingKey = true
            case "[":
                stack.append(Container(isObject: false, keys: []))
                expectingKey = false
            case "}", "]":
                if !stack.isEmpty { stack.removeLast() }
                expectingKey = false
            case ",":
                expectingKey = stack.last?.isObject ?? false
            case ":":
                expectingKey = false
            case "\"":
                var end = index + 1
                var escaped = false
                while end < scalars.count {
                    let scalar = scalars[end]
                    if escaped {
                        escaped = false
                    } else if scalar == "\\" {
                        escaped = true
                    } else if scalar == "\"" {
                        break
                    }
                    end += 1
                }
                if expectingKey, !stack.isEmpty, end < scalars.count {
                    var token = String.UnicodeScalarView()
                    token.append(contentsOf: scalars[index...end])
                    if let key = try? JSONSerialization.jsonObject(
                        with: Data(String(token).utf8), options: .fragmentsAllowed) as? String
                    {
                        if stack[stack.count - 1].keys.contains(key) {
                            duplicates.insert(key)
                        } else {
                            stack[stack.count - 1].keys.insert(key)
                        }
                    }
                }
                expectingKey = false
                index = end
            default:
                break
            }
            index += 1
        }
        return duplicates.sorted()
    }
}
