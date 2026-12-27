import XCTest
@testable import GlidepathCore

/// Tests for pure app-support logic that used to live only in the macOS target:
/// activity-feed summaries, model picker rows, and custom provider field parsing.
final class AppSupportLogicTests: XCTestCase {

    // MARK: - ToolCallSummary

    func testToolCallSummaryDescribesCommonCalls() {
        func call(_ name: String, _ json: String) -> ToolCall {
            ToolCall(id: "c1", name: name, arguments: json)
        }
        XCTAssertEqual(
            ToolCallSummary.describe(call("click", #"{"x":120.4,"y":88,"button":"right","clicks":2}"#)),
            "2× Right click at (120, 88)"
        )
        XCTAssertEqual(
            ToolCallSummary.describe(call("click", #"{"x":10,"y":20}"#)),
            "Left click at (10, 20)"
        )
        XCTAssertEqual(
            ToolCallSummary.describe(call("press_key", #"{"key":"t","modifiers":["cmd","shift"]}"#)),
            "Press cmd+shift+t"
        )
        XCTAssertEqual(
            ToolCallSummary.describe(call("type_text", #"{"text":"hello\nworld"}"#)),
            "Type “hello world”"
        )
        XCTAssertEqual(
            ToolCallSummary.describe(call("drag", #"{"from_x":1,"from_y":2,"to_x":30,"to_y":40}"#)),
            "Drag (1, 2) → (30, 40)"
        )
        XCTAssertEqual(
            ToolCallSummary.describe(call("scroll", #"{"direction":"up","amount":7}"#)),
            "Scroll up 7"
        )
        XCTAssertEqual(ToolCallSummary.describe(call("take_screenshot", #"{"note":"after click"}"#)), "Take a screenshot — after click")
        XCTAssertEqual(ToolCallSummary.describe(call("take_screenshot", "{}")), "Take a screenshot")
        XCTAssertEqual(ToolCallSummary.describe(call("take_photo", #"{"reason":"desk"}"#)), "Take a camera photo — desk")
        XCTAssertEqual(ToolCallSummary.describe(call("request_confirmation", #"{"action":"Delete file"}"#)), "Ask for approval: Delete file")
        XCTAssertEqual(ToolCallSummary.describe(call("focus_app", #"{"app":"Safari"}"#)), "Focus Safari")
        XCTAssertEqual(ToolCallSummary.describe(call("wait", #"{"milliseconds":750}"#)), "Wait 750 ms")
        XCTAssertEqual(ToolCallSummary.describe(call("some_new_tool", "{}")), "Some New Tool")
        // Malformed arguments degrade to placeholders rather than crashing.
        XCTAssertEqual(ToolCallSummary.describe(call("click", "not json")), "Left click at (?, ?)")
    }

    func testToolCallSummaryTruncatesLongTextAndResults() {
        let longText = String(repeating: "a", count: 60)
        let call = ToolCall(id: "c1", name: "type_text", arguments: #"{"text":"\#(longText)"}"#)
        let described = ToolCallSummary.describe(call)
        XCTAssertEqual(described, "Type “" + String(repeating: "a", count: 42) + "…”")

        let ok = ToolExecutionResult(toolCallID: "c1", output: "line one\nline two", isError: false)
        XCTAssertEqual(ToolCallSummary.shortResult(ok), "line one line two")

        let emptyOK = ToolExecutionResult(toolCallID: "c1", output: "   \n ", isError: false)
        XCTAssertEqual(ToolCallSummary.shortResult(emptyOK), "Done")
        let emptyError = ToolExecutionResult(toolCallID: "c1", output: "", isError: true)
        XCTAssertEqual(ToolCallSummary.shortResult(emptyError), "Failed")

        let huge = ToolExecutionResult(toolCallID: "c1", output: String(repeating: "b", count: 300), isError: false)
        XCTAssertEqual(ToolCallSummary.shortResult(huge), String(repeating: "b", count: 180) + "…")
    }

    // MARK: - ModelPickerCatalog

    private func kiloProvider() -> ProviderConfig {
        var config = ProviderPresetCatalog.preset(for: ProviderPresetCatalog.kiloID)!.makeConfig()
        config.models = []
        return config
    }

    func testPickerItemsRankFetchedModelsAndIncludeCapabilityBadges() {
        var provider = kiloProvider()
        provider.models = ["manual/model-b", "vendor/shared"]
        let fetched = [
            ModelInfo(id: "vision/model-a", name: "Vision A", contextLength: 128_000, supportsVision: true, supportsTools: true),
            ModelInfo(id: "text/only", name: "Text Only", contextLength: 32_000, supportsVision: false, supportsTools: true),
            ModelInfo(id: "tools/only", supportsTools: true),
            ModelInfo(id: "vendor/shared", name: "Shared"),
        ]
        let items = ModelPickerCatalog.items(provider: provider, fetched: fetched, activeModel: "manual/model-b")
        XCTAssertEqual(items.map(\.id), ["vision/model-a", "text/only", "tools/only", "vendor/shared", "manual/model-b"])
        XCTAssertEqual(items.map(\.isManual), [false, false, false, false, true])

        XCTAssertEqual(items[0].name, "Vision A")
        XCTAssertEqual(items[0].capability, "Vision + tools")
        XCTAssertEqual(items[0].detail, "128K ctx")
        XCTAssertTrue(items[0].isConfirmed)
        XCTAssertFalse(items[0].isIncompatible)

        XCTAssertEqual(items[1].capability, "Tools")
        XCTAssertTrue(items[1].isIncompatible)
        XCTAssertFalse(items[1].isConfirmed)

        XCTAssertEqual(items[2].capability, "Tools")
        XCTAssertNil(items[2].detail)
        // Name falls back to the ID for unnamed models, but the picker row only shows a secondary name when it differs.
        XCTAssertEqual(items[3].name, "Shared")
        XCTAssertEqual(items[4].name, "")
        XCTAssertTrue(items[4].isManual)
    }

    func testPickerItemsKeepActiveModelVisibleWhenItIsNotListed() {
        let provider = kiloProvider()
        let items = ModelPickerCatalog.items(provider: provider, fetched: [], activeModel: "  custom/active-model  ")
        XCTAssertEqual(items.map(\.id), ["custom/active-model"])
        XCTAssertTrue(items[0].isManual)
        XCTAssertTrue(items[0].capability == nil)
        XCTAssertFalse(items[0].isIncompatible)
    }

    func testPickerItemsDoNotDuplicateTheActiveModel() {
        let fetched = [ModelInfo(id: "vendor/active", name: "Active", supportsVision: true, supportsTools: false)]
        var provider = kiloProvider()
        provider.models = ["vendor/active"]
        let items = ModelPickerCatalog.items(provider: provider, fetched: fetched, activeModel: "vendor/active")
        XCTAssertEqual(items.map(\.id), ["vendor/active"])
        XCTAssertFalse(items[0].isManual)
        XCTAssertEqual(items[0].capability, "Vision")
        XCTAssertFalse(items[0].isConfirmed)
        // Explicitly lacking tool support marks the row as known-incompatible in the picker.
        XCTAssertTrue(items[0].isIncompatible)

        let unfetched = ModelPickerCatalog.items(provider: provider, fetched: [], activeModel: "vendor/active")
        XCTAssertEqual(unfetched.map(\.id), ["vendor/active"])
        XCTAssertTrue(unfetched[0].isManual)

        let emptyActive = ModelPickerCatalog.items(provider: kiloProvider(), fetched: [], activeModel: "   ")
        XCTAssertTrue(emptyActive.isEmpty)
    }

    func testApplyingFetchedModelsPreservesManualIDsForPicker() {
        var provider = kiloProvider()
        provider.models = ["my/private-model"]
        let fetched = [
            ModelInfo(id: "z/last", supportsVision: true, supportsTools: true),
            ModelInfo(id: "a/first", supportsVision: true, supportsTools: true),
        ]
        let updated = ModelCatalogService.applying(models: fetched, to: provider)
        // Fetched IDs come first (in catalog rank order), then the manual ID is preserved.
        XCTAssertEqual(updated.models, ["z/last", "a/first", "my/private-model"])
        let items = ModelPickerCatalog.items(provider: updated, fetched: fetched, activeModel: "my/private-model")
        XCTAssertEqual(items.map(\.id), ["z/last", "a/first", "my/private-model"])
        XCTAssertEqual(items.map(\.isManual), [false, false, true])
    }

    // MARK: - CustomProviderFieldParser

    func testParseHeadersAcceptsCommentsBlankLinesAndColonsInValues() throws {
        let text = """
        # OpenRouter attribution
        HTTP-Referer: https://example.com/app

          X-Title:   Glidepath: test
        Authorization:  Bearer abc:def
        """
        let headers = try CustomProviderFieldParser.parseHeaders(text)
        XCTAssertEqual(headers["HTTP-Referer"], "https://example.com/app")
        XCTAssertEqual(headers["X-Title"], "Glidepath: test")
        XCTAssertEqual(headers["Authorization"], "Bearer abc:def")
        XCTAssertEqual(headers.count, 3)
        XCTAssertTrue(try CustomProviderFieldParser.parseHeaders("  \n# only comments\n").isEmpty)
    }

    func testParseHeadersReportsTheBadLine() {
        XCTAssertThrowsError(try CustomProviderFieldParser.parseHeaders("Good: value\nBad header without colon\n")) { error in
            XCTAssertEqual(error as? CustomProviderFieldError, .invalidHeader(lineNumber: 2, line: "Bad header without colon"))
            XCTAssertTrue(error.localizedDescription.contains("line 2"))
        }
        XCTAssertThrowsError(try CustomProviderFieldParser.parseHeaders(": value")) { error in
            XCTAssertEqual(error as? CustomProviderFieldError, .invalidHeader(lineNumber: 1, line: ": value"))
        }
    }

    func testParseExtraBodyAcceptsObjectsAndRejectsOtherJSON() throws {
        XCTAssertTrue(try CustomProviderFieldParser.parseExtraBody("   \n").isEmpty)
        let extra = try CustomProviderFieldParser.parseExtraBody(#"{"provider":{"order":["openai"]},"temperature":0.2,"extra":true}"#)
        XCTAssertEqual(extra["provider"]?["order"]?[0]?.stringValue, "openai")
        XCTAssertEqual(extra["temperature"]?.doubleValue, 0.2)
        XCTAssertEqual(extra["extra"]?.boolValue, true)

        XCTAssertThrowsError(try CustomProviderFieldParser.parseExtraBody("{ not json")) { error in
            XCTAssertEqual(error as? CustomProviderFieldError, .invalidJSON)
        }
        XCTAssertThrowsError(try CustomProviderFieldParser.parseExtraBody(#"[1,2,3]"#)) { error in
            XCTAssertEqual(error as? CustomProviderFieldError, .jsonNotObject)
        }
        XCTAssertThrowsError(try CustomProviderFieldParser.parseExtraBody(#""just a string""#)) { error in
            XCTAssertEqual(error as? CustomProviderFieldError, .jsonNotObject)
        }
        XCTAssertFalse(CustomProviderFieldError.invalidJSON.errorDescription?.isEmpty ?? true)
        XCTAssertFalse(CustomProviderFieldError.jsonNotObject.errorDescription?.isEmpty ?? true)
    }
}
