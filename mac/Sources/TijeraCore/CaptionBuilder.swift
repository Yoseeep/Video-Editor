/// Reparte las palabras transcritas en subtítulos fáciles de leer.
public enum CaptionBuilder {
    private static let longestPause = 0.7
    private static let longestCaption = 6.0
    // Los tiempos vienen con decimales: 1,2 - 0,5 no es exactamente 0,7.
    private static let tolerance = 1e-6

    public static func build(_ words: [Word], lineLength: Int = 42) -> [Caption] {
        var groups: [[Word]] = []
        for word in words {
            if let group = groups.last, let first = group.first, let previous = group.last,
               !endsSentence(previous.text),
               word.range.start - previous.range.end < longestPause - tolerance,
               word.range.end - first.range.start <= longestCaption + tolerance,
               fits((group + [word]).map(\.text), lineLength) {
                groups[groups.count - 1].append(word)
            } else {
                groups.append([word])
            }
        }
        return groups.map { Caption(range: TimeRange(start: $0[0].range.start, end: $0[$0.count - 1].range.end), words: $0) }
    }

    /// Las líneas del texto. Si hacen falta dos, quedan lo más parecidas posible. Una palabra nunca se parte.
    public static func wrap(_ text: String, lineLength: Int) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let whole = words.joined(separator: " ")
        if whole.count <= lineLength { return [whole] }
        if let two = twoLines(words, lineLength) { return two }
        var lines: [String] = []
        for word in words {
            if let last = lines.last, last.count + 1 + word.count <= lineLength {
                lines[lines.count - 1] = last + " " + word
            } else {
                lines.append(word)
            }
        }
        return lines
    }

    private static func twoLines(_ words: [String], _ lineLength: Int) -> [String]? {
        (1..<max(words.count, 1))
            .map { [words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")] }
            .filter { $0.allSatisfy { $0.count <= lineLength } }
            .min { abs($0[0].count - $0[1].count) < abs($1[0].count - $1[1].count) }
    }

    private static func fits(_ words: [String], _ lineLength: Int) -> Bool {
        words.joined(separator: " ").count <= lineLength || twoLines(words, lineLength) != nil
    }

    private static func endsSentence(_ word: String) -> Bool {
        // La frase puede acabar en «?" o en ?».
        let end = word.last { !"\"'»”’)]".contains($0) }
        return end.map { ".?!…。？！".contains($0) } ?? false
    }
}
