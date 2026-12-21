import XCTest
import UIKit
@testable import PunchMark

final class CaptureTests: XCTestCase {
    func testRepeatStartsWithRoomAndTradeOnly() {
        var old = Finding(title: "Cabinet alignment", location: " Lobby ", assignee: "Joinery ",
                          status: .closed, notes: "Note", response: "Repaired", before: [UUID()], after: [UUID()])
        old.number = 17
        old.priority = .urgent
        old.dueDate = Date()
        old.events = [StatusEvent(date: Date(), status: .closed)]
        let next = CaptureDefaults.next(after: old)
        XCTAssertNotEqual(next.id, old.id)
        XCTAssertEqual(next.number, 0)
        XCTAssertEqual(next.location, "Lobby")
        XCTAssertEqual(next.assignee, "Joinery")
        XCTAssertEqual(next.status, .open)
        XCTAssertEqual(next.priority, .normal)
        XCTAssertNil(next.dueDate)
        XCTAssertTrue(next.title.isEmpty && next.notes.isEmpty && next.response.isEmpty)
        XCTAssertTrue(next.photoKeys.isEmpty && next.events.isEmpty)
        XCTAssertFalse(next.valid)
    }

    func testRecentValuesUseLatestUniqueSpellingAndIgnoreBlank() {
        let records = [
            Finding(location: "ROOM 1", assignee: "Oak", updated: Date(timeIntervalSince1970: 1)),
            Finding(location: "Lobby", assignee: "Stone", updated: Date(timeIntervalSince1970: 2)),
            Finding(location: " Room 1 ", assignee: " OAK", updated: Date(timeIntervalSince1970: 3)),
            Finding(location: "", assignee: " ", updated: Date(timeIntervalSince1970: 4))
        ]
        XCTAssertEqual(CaptureDefaults.recent(records, field: \.location), ["Room 1", "Lobby"])
        XCTAssertEqual(CaptureDefaults.recent(records, field: \.assignee), ["OAK", "Stone"])
    }

    func testAnnotationCannotReplaceSavedKeyBeforeCommit() {
        let first = UUID(), second = UUID()
        let original = [first, second]
        var edited = original
        var staged = [second: Data([4])]
        CaptureStaging.replace(first, with: Data([5]), keys: &edited, pending: &staged)
        let replacement = edited[0]
        XCTAssertNotEqual(first, replacement)
        XCTAssertEqual(edited[1], second)
        XCTAssertEqual(original, [first, second])
        XCTAssertEqual(staged[replacement], Data([5]))
        XCTAssertNil(staged[first])
        CaptureStaging.replace(replacement, with: Data([6]), keys: &edited, pending: &staged)
        XCTAssertNil(staged[replacement])
        XCTAssertEqual(staged[edited[0]], Data([6]))
        XCTAssertEqual(staged[second], Data([4]))
        XCTAssertEqual(staged.count, 2)
        let prior = edited
        CaptureStaging.replace(UUID(), with: Data([7]), keys: &edited, pending: &staged)
        XCTAssertEqual(edited, prior)
        XCTAssertEqual(staged.count, 2)
    }

    func testMarkupClampsAndMatchesReversedEllipseDragAtFullSize() throws {
        let preview = CGSize(width: 300, height: 150)
        XCTAssertEqual(CaptureMark.point(CGPoint(x: -20, y: 170), in: preview), CGPoint(x: 0, y: 1))
        let ellipse = CaptureMark(tool: .ellipse, points: [
            CaptureMark.point(CGPoint(x: 225, y: 120), in: preview),
            CaptureMark.point(CGPoint(x: 75, y: 30), in: preview)
        ])
        let path = try XCTUnwrap(ellipse.path(in: CGSize(width: 1200, height: 600)))
        let bounds = path.boundingBoxOfPath
        XCTAssertEqual(bounds.minX, 300, accuracy: 0.01)
        XCTAssertEqual(bounds.minY, 120, accuracy: 0.01)
        XCTAssertEqual(bounds.width, 600, accuracy: 0.01)
        XCTAssertEqual(bounds.height, 360, accuracy: 0.01)
    }

    func testArrowDirectionAndDegenerateMarks() throws {
        let size = CGSize(width: 200, height: 200)
        for tool in CaptureTool.allCases {
            XCTAssertNil(CaptureMark(tool: tool, points: [.zero, .zero]).path(in: size))
            XCTAssertNil(CaptureMark(tool: tool, points: [.zero, CGPoint(x: 1, y: 1)]).path(in: .zero))
        }
        let arrow = CaptureMark(tool: .arrow, points: [CGPoint(x: 0.9, y: 0.5), CGPoint(x: 0.1, y: 0.5)])
        let path = try XCTUnwrap(arrow.path(in: size))
        XCTAssertEqual(path.boundingBoxOfPath.minX, 20, accuracy: 0.01)
        XCTAssertEqual(path.boundingBoxOfPath.maxX, 180, accuracy: 0.01)
        XCTAssertGreaterThan(path.boundingBoxOfPath.height, 0)
        let loop = CaptureMark(tool: .pen, points: [.zero, CGPoint(x: 0.7, y: 0.5), .zero])
        XCTAssertNotNil(loop.path(in: size))
    }

    @MainActor
    func testEncodedAnnotationAndInvalidImage() throws {
        XCTAssertThrowsError(try PhotoCodec.shrink(Data([0, 1, 2])))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 80)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
        }
        let marks = CaptureTool.allCases.map {
            CaptureMark(tool: $0, points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.8)])
        }
        let clean = try PhotoCodec.encode(image)
        let marked = try PhotoCodec.encode(image, marks: marks)
        XCTAssertNotEqual(clean, marked)
        let decoded = try XCTUnwrap(UIImage(data: marked))
        XCTAssertEqual(decoded.size, CGSize(width: 160, height: 80))
    }
}
