import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import NoteInk

@Suite("Ink values")
struct InkModelTests {

    @Test("Strokes round-trip through Codable, absent sensor values stay absent (I-D-2, I-D-3)", .timeLimit(.minutes(1)))
    func roundTrip() throws {
        let stroke = InkStroke(kind: .pen, color: InkColor(red: 0.2, green: 0.3, blue: 0.4), width: 2.5, samples: [
            InkSample(location: CGPoint(x: 1, y: 2), timeOffset: 0, force: 0.5, altitude: 1.2, azimuth: CGVector(dx: 1, dy: 0), roll: 0.3),
            InkSample(location: CGPoint(x: 3, y: 4), timeOffset: 0.01),
        ])
        let data = try JSONEncoder().encode(stroke)
        let decoded = try JSONDecoder().decode(InkStroke.self, from: data)
        #expect(decoded == stroke)
        #expect(decoded.samples[1].force == nil && decoded.samples[1].altitude == nil && decoded.samples[1].roll == nil)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"v\":1"))
    }

    @Test("A newer format version is rejected with a typed error; version 1 decodes (I-D-3)", .timeLimit(.minutes(1)))
    func versions() throws {
        let id = UUID()
        let v1 = #"{"v":1,"id":"\#(id.uuidString)","kind":"marker","color":{"red":1,"green":0,"blue":0,"alpha":0.5,"isAdaptive":false},"width":12,"samples":[{"location":[5,6],"timeOffset":0}]}"#
        let stroke = try JSONDecoder().decode(InkStroke.self, from: Data(v1.utf8))
        #expect(stroke.id == id && stroke.kind == .marker && stroke.samples.first?.location == CGPoint(x: 5, y: 6))
        let v2 = v1.replacingOccurrences(of: "\"v\":1", with: "\"v\":2")
        #expect(throws: InkFormatError.unsupportedVersion(2)) {
            try JSONDecoder().decode(InkStroke.self, from: Data(v2.utf8))
        }
    }

    @Test("Adaptive ink inverts in dark appearance; components are clamped", .timeLimit(.minutes(1)))
    func colors() {
        let black = InkColor.black
        #expect(black.resolved(in: .light) == (0, 0, 0, 1))
        #expect(black.resolved(in: .dark) == (1, 1, 1, 1))
        let fixed = InkColor(red: 0, green: 0, blue: 0)
        #expect(fixed.resolved(in: .dark) == (0, 0, 0, 1))
        let clamped = InkColor(red: 2, green: -1, blue: .nan, alpha: 3)
        #expect(clamped.red == 1 && clamped.green == 0 && clamped.blue == 0 && clamped.alpha == 1)
        #expect(InkSample(location: .zero, force: 3).force == 1)
    }
}
