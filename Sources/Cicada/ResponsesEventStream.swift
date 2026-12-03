import Foundation

struct ChatGPTStreamParser {
    enum ParseError: Error, Equatable {
        case malformed
        case failed(String)
        case incomplete(String)
        case notCompleted
        case empty
    }

    private var eventType: String?
    private var dataLines: [String] = []
    private(set) var text = ""
    private(set) var completed = false

    mutating func consume(_ line: String) throws {
        if line.isEmpty {
            try flushEvent()
            eventType = nil
            dataLines = []
            return
        }
        if line.hasPrefix("event:") {
            eventType = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        } else if line.hasPrefix("data:") {
            var value = String(line.dropFirst(5))
            if value.first == " " { value.removeFirst() }
            dataLines.append(value)
        }
    }

    mutating func finish() throws -> String {
        try flushEvent()
        guard completed else { throw ParseError.notCompleted }
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw ParseError.empty }
        return result
    }

    private mutating func flushEvent() throws {
        guard !dataLines.isEmpty else { return }
        let raw = dataLines.joined(separator: "\n")
        dataLines = []
        guard raw != "[DONE]", let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if raw == "[DONE]" { return }
            throw ParseError.malformed
        }
        let type = root["type"] as? String ?? eventType ?? ""
        switch type {
        case "response.output_text.delta":
            if let delta = root["delta"] as? String { text += delta }
        case "response.completed":
            completed = true
            if text.isEmpty, let response = root["response"] as? [String: Any],
               let output = response["output"] as? [[String: Any]] {
                for item in output {
                    guard let content = item["content"] as? [[String: Any]] else { continue }
                    for part in content where part["type"] as? String == "output_text" {
                        text += part["text"] as? String ?? ""
                    }
                }
            }
        case "response.failed", "error":
            throw ParseError.failed(Self.code(root))
        case "response.incomplete":
            throw ParseError.incomplete(Self.code(root))
        default:
            break
        }
    }

    private static func code(_ root: [String: Any]) -> String {
        let response = root["response"] as? [String: Any]
        let error = (response?["error"] ?? root["error"]) as? [String: Any]
        return error?["code"] as? String ?? root["code"] as? String ?? "response_failed"
    }
}
