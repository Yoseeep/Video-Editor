import Foundation
import Testing
@testable import TijeraCore

/// Palabras seguidas de 0,25 s cada una.
func spoken(_ text: String, from start: Double = 0, each length: Double = 0.25) -> [Word] {
    text.split(separator: " ").enumerated().map { index, word in
        Word(text: String(word), range: TimeRange(start: start + Double(index) * length, end: start + Double(index + 1) * length))
    }
}

@Suite struct CaptionBuilderTests {
    private struct Fixture: Decodable {
        struct Expected: Decodable { let lines: [String]; let start, end: Double }
        struct Entry: Decodable {
            let name: String
            let words: [Word]
            let expected: [Expected]
            enum Key: CodingKey { case name, words, expected }
            init(from decoder: any Decoder) throws {
                let box = try decoder.container(keyedBy: Key.self)
                name = try box.decode(String.self, forKey: .name)
                expected = try box.decode([Expected].self, forKey: .expected)
                var list = try box.nestedUnkeyedContainer(forKey: .words)
                var words: [Word] = []
                while !list.isAtEnd {
                    var word = try list.nestedUnkeyedContainer()
                    words.append(Word(text: try word.decode(String.self),
                                      range: TimeRange(start: try word.decode(Double.self), end: try word.decode(Double.self))))
                }
                self.words = words
            }
        }
        let lineLength: Int
        let cases: [Entry]
    }

    @Test func matchesTheSharedCases() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../shared/fixtures/captions.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        #expect(!fixture.cases.isEmpty)
        for entry in fixture.cases {
            let captions = CaptionBuilder.build(entry.words, lineLength: fixture.lineLength)
            #expect(captions.map { CaptionBuilder.wrap($0.text, lineLength: fixture.lineLength) } == entry.expected.map(\.lines), "\(entry.name)")
            #expect(captions.map(\.range) == entry.expected.map { TimeRange(start: $0.start, end: $0.end) }, "\(entry.name)")
        }
    }

    @Test(arguments: [42, 24]) func neverMoreThanTwoLines(_ length: Int) {
        let words = spoken((0..<300).map { String(repeating: "a", count: $0 % 11 + 1) }.joined(separator: " "), each: 0.05)
        let captions = CaptionBuilder.build(words, lineLength: length)
        #expect(captions.flatMap(\.words) == words)
        for caption in captions {
            let lines = CaptionBuilder.wrap(caption.text, lineLength: length)
            #expect(lines.count <= 2 && lines.allSatisfy { $0.count <= length })
        }
    }

    @Test func neverLongerThanSixSeconds() {
        let captions = CaptionBuilder.build(spoken((0..<60).map { _ in "a" }.joined(separator: " "), each: 0.35))
        #expect(captions.count > 1 && captions.allSatisfy { $0.range.duration <= 6.0001 })
    }

    @Test func singleHugeWordIsKept() {
        let huge = String(repeating: "x", count: 60)
        let captions = CaptionBuilder.build(spoken("uno \(huge) dos"))
        #expect(captions.map(\.text) == ["uno", huge, "dos"])
        #expect(CaptionBuilder.wrap(huge, lineLength: 42) == [huge])
    }

    @Test func noWordsNoCaptions() {
        #expect(CaptionBuilder.build([]).isEmpty)
        #expect(CaptionBuilder.wrap("", lineLength: 42).isEmpty)
    }
}
