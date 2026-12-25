/// El formato `.srt`, que entienden casi todos los reproductores y YouTube.
public enum SubRip {
    public static func text(_ captions: [ShownCaption], lineLength: Int = 42) -> String {
        captions.enumerated().map { index, caption in
            let lines = CaptionBuilder.wrap(caption.text, lineLength: lineLength).joined(separator: "\n")
            return "\(index + 1)\n\(stamp(caption.range.start)) --> \(stamp(caption.range.end))\n\(lines)\n\n"
        }.joined()
    }

    private static func stamp(_ seconds: Double) -> String {
        let total = Int((seconds * 1_000).rounded())
        func pad(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(width - digits.count, 0)) + digits
        }
        return "\(pad(total / 3_600_000, 2)):\(pad(total / 60_000 % 60, 2)):\(pad(total / 1_000 % 60, 2)),\(pad(total % 1_000, 3))"
    }
}
