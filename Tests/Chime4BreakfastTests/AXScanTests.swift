import XCTest
@testable import Chime4BreakfastApp

final class AXScanTests: XCTestCase {
    func test_detects_stop_and_generation_status_labels() {
        XCTAssertTrue(AXScan.indicatesGenerating(["Stop"]))
        XCTAssertTrue(AXScan.indicatesGenerating(["Stop generating response"]))
        XCTAssertTrue(AXScan.indicatesGenerating(["Thinking..."]))
        XCTAssertTrue(AXScan.indicatesGenerating(["Responding…"]))
        XCTAssertTrue(AXScan.indicatesGenerating(["Generating"]))
    }

    func test_does_not_treat_normal_sentence_as_generation_status() {
        XCTAssertFalse(AXScan.indicatesGenerating(["Please stop after this step is complete."]))
        XCTAssertFalse(AXScan.indicatesGenerating(["The implementation finished generating assets."]))
    }

    func test_generation_scan_reads_control_metadata_attributes() {
        XCTAssertEqual(
            AXScan.generationIndicatorAttributes,
            ["AXValue", "AXTitle", "AXDescription", "AXHelp", "AXIdentifier"]
        )
    }
    func testRecognizesActualChineseCodexControls() {
        for label in ["停止", "正在思考", "停止生成", "停止响应", "正在生成…"] {
            XCTAssertTrue(AXScan.indicatesGenerating([label]), label)
        }
        XCTAssertFalse(AXScan.indicatesGenerating(["请在完成后停止这个任务。", "已思考 12 秒"]))
    }


    func testAttentionNeedsRealScopedButtonsAndUnambiguousLabels() {
        for label in ["允许一次", "本次允许", "批准一次", " Allow this time ", "Approve once", "仅允许一次"] {
            XCTAssertEqual(AttentionControl.match(label, role: "AXButton", inSidebar: false), .approval, label)
        }
        for label in ["提交答案", "提交回答", "Submit answers", "Submit answer"] {
            XCTAssertEqual(AttentionControl.match(label, role: "AXButton", inSidebar: false), .answer, label)
        }
        for label in ["提交", "发送", "Allow", "Submit", "请点击允许一次", "审批文档", "Allow once more"] {
            XCTAssertNil(AttentionControl.match(label, role: "AXButton", inSidebar: false), label)
        }
        XCTAssertNil(AttentionControl.match("允许一次", role: "AXStaticText", inSidebar: false))
        XCTAssertNil(AttentionControl.match("允许一次", role: "AXButton", inSidebar: true))
    }
}
