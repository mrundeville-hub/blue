import Foundation

/// What the search field answers by itself: sums ("18*1.2") and emoji (":fire"). Nothing leaves the Mac.
enum Answers {
    struct Answer { let shown: String, copied: String, glyph: String }

    static func `for`(_ text: String) -> [Answer] {
        let s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix(":") { return emoji(String(s.dropFirst())).map { Answer(shown: $1, copied: $0, glyph: $0) } }
        guard let v = calculate(s) else { return [] }
        let n = v.formatted(.number.precision(.significantDigits(1...12)).locale(Locale(identifier: "en_US")))
        return [Answer(shown: n, copied: n.replacingOccurrences(of: ",", with: ""), glyph: "=")]
    }

    static func emoji(_ q: String) -> [(String, String)] {
        let words = q.uppercased().split { $0 == " " || $0 == "_" }
        guard q.count >= 2 else { return [] }
        var found: [(String, String)] = []
        for range in [0x2600...0x27BF, 0x2B00...0x2BFF, 0x1F300...0x1FAFF] as [ClosedRange<UInt32>] {
            for v in range {
                guard let s = Unicode.Scalar(v), s.properties.isEmoji, !s.properties.isEmojiModifier, let name = s.properties.name else { continue }
                let parts = name.split { $0 == " " || $0 == "-" }
                guard words.allSatisfy({ w in parts.contains { $0.hasPrefix(w) } }) else { continue }
                found.append((s.properties.isEmojiPresentation ? String(s) : String(s) + "\u{FE0F}", name.capitalized))
            }
        }
        return Array(found.sorted { $0.1.count < $1.1.count }.prefix(6)) // ":fire" is Fire before Fire Engine
    }

    /// + − × ÷ ^ and brackets; "15%" is 0.15. nil when it isn't a sum.
    static func calculate(_ text: String) -> Double? {
        let s = Array(text.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: ".").filter { $0 != " " })
        guard s.count < 200, s.dropFirst().contains(where: { "+-*/^%".contains($0) }) else { return nil }
        var i = 0
        func number() -> Double? {
            let start = i
            while i < s.count, s[i].isASCII, s[i].isNumber || s[i] == "." { i += 1 }
            return Double(String(s[start..<i]))
        }
        func atom() -> Double? {
            guard i < s.count else { return nil }
            var v: Double?
            if s[i] == "(" {
                i += 1
                v = sum()
                guard i < s.count, s[i] == ")" else { return nil }
                i += 1
            } else { v = number() }
            while v != nil, i < s.count, s[i] == "%" { i += 1; v = v! / 100 }
            return v
        }
        func power() -> Double? {
            if i < s.count, s[i] == "-" { i += 1; return power().map { -$0 } }
            guard let base = atom() else { return nil }
            guard i < s.count, s[i] == "^" else { return base }
            i += 1
            return power().map { pow(base, $0) }
        }
        func product() -> Double? {
            guard var v = power() else { return nil }
            while i < s.count, s[i] == "*" || s[i] == "/" {
                let times = s[i] == "*"
                i += 1
                guard let r = power() else { return nil }
                v = times ? v * r : v / r
            }
            return v
        }
        func sum() -> Double? {
            guard var v = product() else { return nil }
            while i < s.count, s[i] == "+" || s[i] == "-" {
                let plus = s[i] == "+"
                i += 1
                guard let r = product() else { return nil }
                v = plus ? v + r : v - r
            }
            return v
        }
        guard let v = sum(), i == s.count, v.isFinite else { return nil }
        return v
    }
}
