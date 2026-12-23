import Foundation

/// Money in the Convert command: "$20", "1 500 ₽", "€1.2m", "100 тыс. тенге". Rates come once a day, and only when
/// something is converted; the service is asked for its whole table, never told the amount.
enum Money {
    static let targetKey = "convertMoneyTo" // "" = the region's own
    static let source = "https://www.exchangerate-api.com"

    static var target: String {
        let own = UserDefaults.standard.string(forKey: targetKey) ?? ""
        return own.isEmpty ? Locale.current.currency?.identifier ?? "USD" : own
    }

    // "Pounds" and "фунты" alone are weight (TextCommands.converted), so money needs £, GBP or "sterling".
    private static let names: [(String, String)] = [
        ("us\\$|\\$|dollars?|bucks?|доллар[а-я]*|бакс[а-я]*", "USD"), ("€|euros?|евро", "EUR"), ("£|pounds? sterling|фунт[а-я]* стерлингов", "GBP"),
        ("₽|rubles?|roubles?|руб(?:л[а-я]*)?|р", "RUB"), ("₸|tenge|тенге|тг", "KZT"), ("som|сом(?:а|ов)?", "KGS"), ("₴|hryvnias?|грн|гривен|гривн[а-я]*", "UAH"),
        ("₾|lari|лари", "GEL"), ("₺|tl|lira|лир[а-я]?", "TRY"), ("cn¥|yuan|元|юан[а-я]*", "CNY"), ("jp¥|¥|yen|円|иен[а-я]?|йен[а-я]?", "JPY"), ("₹|rs|rupees?|рупи[а-я]+", "INR"),
        ("₩|won", "KRW"), ("₪|shekels?|шекел[а-я]*", "ILS"), ("฿|baht|бат(?:а|ов)?", "THB"), ("₫", "VND"), ("₱", "PHP"), ("zł|zloty", "PLN"), ("r\\$", "BRL"), ("a\\$", "AUD"),
        ("c\\$|ca\\$", "CAD"), ("hk\\$", "HKD"), ("s\\$", "SGD"), ("nz\\$", "NZD"), ("chf|francs?", "CHF"), ("֏|драм[а-я]*", "AMD"), ("₼|манат[а-я]*", "AZN"), ("дирхам[а-я]*|dirhams?", "AED"),
    ]
    private static let scales: [(String, Double)] = [("k|thousand|тыс|тысяч[а-я]?", 1e3), ("m|mln|million|млн|миллион[а-я]*", 1e6), ("b|bn|billion|млрд|миллиард[а-я]*", 1e9)]

    /// The amount and its currency's code.
    static func read(_ text: String) -> (Double, String)? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard s.count < 60, let m = s.wholeMatch(of: /([^\d−-]*?)\s*([-−]?\d(?:[\d\s.,]*\d)?)\s*(\p{L}*)\.?\s*([^\d\s].*?)?\.?/), let n = number(String(m.2)) else { return nil }
        let before = String(m.1), word = String(m.3), after = String(m.4 ?? "")
        func whole(_ s: String, _ pattern: String) -> Bool { s.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil }
        func code(_ s: String) -> String? {
            guard !s.isEmpty else { return nil }
            return names.first { whole(s, $0.0) }?.1 ?? (s.count == 3 && Locale.commonISOCurrencyCodes.contains(s.uppercased()) ? s.uppercased() : nil)
        }
        let scale = scales.first { whole(word, $0.0) }?.1
        // The currency is on one side only: "$ 5k", "5k $", "5 zł", "5 pounds sterling".
        if !before.isEmpty {
            guard after.isEmpty, word.isEmpty || scale != nil, let c = code(before) else { return nil }
            return (n * (scale ?? 1), c)
        }
        if let scale, let c = code(after) { return (n * scale, c) }
        return code([word, after].filter { !$0.isEmpty }.joined(separator: " ")).map { (n, $0) }
    }

    /// "1,500" and "1 500" are a thousand and a half, "1,5" one and a half; "1.234,56" and "1,234.56" both read right.
    static func number(_ text: String) -> Double? {
        var n = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "−", with: "-")
        if let dot = n.lastIndex(of: "."), let comma = n.lastIndex(of: ",") {
            n = dot > comma ? n.replacingOccurrences(of: ",", with: "") : n.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else if n.range(of: #"^-?[1-9]\d{0,2}(,\d{3})+$|^-?[1-9]\d{0,2}(\.\d{3}){2,}$"#, options: .regularExpression) != nil {
            n = n.filter { $0 != "," && $0 != "." }
        }
        return Double(n.replacingOccurrences(of: ",", with: "."))
    }

    struct Rates: Codable { let result: String, time_last_update_unix: Double, rates: [String: Double] }

    /// In the user's currency; what is already in it goes to dollars, and dollars to euros.
    static func convert(_ amount: Double, _ from: String, to target: String, _ rates: [String: Double]) -> (Double, String)? {
        let to = from != target ? target : from == "USD" ? "EUR" : "USD"
        guard let a = rates[from], let b = rates[to], a > 0 else { return nil }
        return (amount / a * b, to)
    }

    static func written(_ v: Double, _ code: String) -> String {
        let style = FloatingPointFormatStyle<Double>.Currency(code: code).presentation(.narrow)
        return v.formatted(abs(v) >= 100 ? style.precision(.fractionLength(0)) : abs(v) >= 1 ? style : style.precision(.significantDigits(1...3)))
    }

    private static let file = URL.cachesDirectory.appending(path: "Samesame/rates.json")

    /// Today's, else the last ones that came.
    static func rates() async -> Rates? {
        let kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Rates.self, from: $0) }
        if let kept, Date.now.timeIntervalSince1970 - kept.time_last_update_unix < 26 * 3600 { return kept }
        guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: URL(string: "https://open.er-api.com/v6/latest/USD")!, timeoutInterval: 10)),
              let new = try? JSONDecoder().decode(Rates.self, from: data), new.result == "success" else { return kept }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return new
    }
}
