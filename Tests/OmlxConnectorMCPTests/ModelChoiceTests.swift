import XCTest

@testable import OmlxConnectorMCP

/// Which model a call gets that names none (#50).
final class ModelChoiceTests: XCTestCase {

    private func model(
        _ id: String, loaded: Bool = false, type: String? = "llm", config: String? = nil, marked: Bool = false, hidden: Bool = false
    ) -> ModelInfo {
        ModelInfo(id: id, contextWindow: nil, loaded: loaded, type: type, configType: config, isMarked: marked, isHidden: hidden)
    }

    // spectra-scenario: server-model-choice / Nobody names a model / which one is chosen
    func testWhichModelIsChosen() {
        let ocr = model("Reader-8bit", loaded: true, type: "vlm", config: "glm_ocr", marked: true)
        let speech = model("Speech", loaded: true, type: "audio_stt")
        let hidden = model("Hidden", loaded: true, hidden: true)
        for (models, expected) in [
            ([ocr, speech, hidden, model("A"), model("B", loaded: true)], "B"),
            ([model("A", loaded: true), model("B", loaded: true, type: "vlm", marked: true)], "B"),
            ([model("A"), model("B", marked: true)], "B"),
            ([model("A", loaded: true), model("B", marked: true)], "A"),
            ([model("A"), model("B")], "A"),
            ([model("GLM-OCR-8bit", loaded: true, type: "vlm"), model("A")], "A"),
            ([model("Old", loaded: true, type: nil)], "Old"),
            ([model("dots.ocr", loaded: true, type: "vlm"), model("olmOCR-2-7B", loaded: true, type: "vlm"), model("SocraticLM-7B")], "SocraticLM-7B"),
            ([ocr, speech, hidden], nil), ([], nil),
        ] as [([ModelInfo], String?)] {
            XCTAssertEqual(ModelInfo.choice(from: models)?.id, expected)
        }
    }

    func testWhatOmlxSaysAboutAModelIsRead() async throws {
        let unusable = [
            #""id":"Hidden","loaded":true,"is_hidden":true"#, #""id":"Draft","loaded":true,"is_helper":true"#,
            #""id":"Reader","loaded":true,"config_model_type":"glm_ocr""#, #""id":"Gguf","model_format":"gguf""#,
            #""id":"Plain""#,
        ]
        for (more, expected) in [
            ([], "Plain"), ([#""id":"Pinned","pinned":true"#], "Pinned"), ([#""id":"Favorite","is_favorite":true"#], "Favorite"),
        ] as [([String], String)] {
            let rows = (unusable + more).map { "{\($0),\"model_type\":\"llm\"}" }.joined(separator: ",")
            let server = try FakeHTTPServer { _ in .init(status: 200, body: "{\"models\":[\(rows)]}") }
            defer { server.stop() }
            let client = OmlxClient(baseURL: URL(string: "http://127.0.0.1:\(server.port)")!, timeout: 5)
            let models = try await client.listModels()
            XCTAssertEqual(ModelInfo.choice(from: models)?.id, expected)
        }
    }

    // spectra-scenario: server-model-choice / No model is for text / only an OCR model
    func testWithoutATextModelTheCallSaysWhatToDo() async throws {
        let server = try FakeHTTPServer { _ in
            .init(status: 200, body: #"{"models":[{"id":"Reader","loaded":true,"model_type":"vlm","config_model_type":"deepseekocr_2"}]}"#)
        }
        defer { server.stop() }
        let client = OmlxClient(baseURL: URL(string: "http://127.0.0.1:\(server.port)")!, timeout: 5)
        do {
            _ = try await client.complete(
                prompt: "hi", system: nil, model: nil, maxTokens: 5, temperature: nil, thinking: false)
            XCTFail("has to fail")
        } catch { XCTAssertTrue(describeForDisplay(error).contains("OMLX_MODEL"), describeForDisplay(error)) }
        XCTAssertEqual(server.received.map(\.path), ["/v1/models/status"], "nothing was sent to the OCR model")
    }

    func testATimeLimitIsShownAsItWasSet() {
        for (seconds, text) in [(1_000_001.0, "1000001 seconds"), (120, "120 seconds"), (0.5, "0.5 seconds")] {
            let message = OmlxError.timedOut(baseURL: "http://127.0.0.1:1", seconds: seconds).errorDescription ?? ""
            XCTAssertTrue(message.contains("within \(text)"), message)
        }
    }
}
