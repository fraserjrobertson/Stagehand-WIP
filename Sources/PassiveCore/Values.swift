import Foundation

/// A value said aloud, normalised: a date as yyyy-MM-dd, a number as digits.
public struct SpokenValue: Codable, Hashable, Sendable {
    public var kind: String
    public var value: String
    public init(kind: String, value: String) { self.kind = kind; self.value = value }
}

/// Dates and numbers in speech, read with Foundation's own date detector. Carried over from the earlier prompter app's
/// date handling (spelled-out ordinals, next occurrence when no year is said), plus number words.
/// Language-level only: nothing here knows any app.
public enum Values {
    public static func read(_ text: String, today: Date = Date()) -> [SpokenValue] {
        var out: [SpokenValue] = []
        let words = Words.tokens(text)
        var rest = words
        if let d = date(words, today: today) {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            out.append(SpokenValue(kind: "date", value: f.string(from: d.date)))
            rest = d.rest
        }
        for n in numbers(rest) {
            out.append(SpokenValue(kind: "number", value: String(n.value)))
        }
        return out
    }

    /// The kind of a value as typed into a field: "date", "number", or nil for free text.
    public static func kind(of text: String) -> String? {
        if text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return "date" }
        let v = read(text)
        if v.count == 1, Words.tokens(text).count <= 4 { return v[0].kind }
        return nil
    }

    // MARK: Dates

    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
                         "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"]
    static let days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "tomorrow", "today"]

    /// The date said, if any, and which words said it. Without a year: the next one to come.
    static func date(_ words: [String], today: Date) -> (date: Date, rest: [String])? {
        let w = ordinals(words)
        let text = w.joined(separator: " ")
        guard text.range(of: #"\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b|\b\d{1,2}(st|nd|rd|th)\b|\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today)\b|\d{1,2}/\d{1,2}"#,
                         options: [.regularExpression, .caseInsensitive]) != nil,
              let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let hit = det.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), var date = hit.date else { return nil }
        let cal = Calendar(identifier: .gregorian)
        // NSDataDetector reads relative to the real now; re-anchor to `today` for weekdays and "tomorrow"
        let saidYear = text.range(of: #"\b(19|20)\d\d\b"#, options: .regularExpression) != nil
        if let day = w.first(where: { days.contains($0) }), !w.contains(where: { months.contains($0) }) {
            if day == "today" { date = today } else if day == "tomorrow" { date = cal.date(byAdding: .day, value: 1, to: today)! }
            else if let target = days.firstIndex(of: day) {
                let want = target == 6 ? 1 : target + 2   // gregorian weekday: Sunday 1
                var d = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: today))!
                while cal.component(.weekday, from: d) != want { d = cal.date(byAdding: .day, value: 1, to: d)! }
                date = d
            }
        } else if !saidYear {
            var c = cal.dateComponents([.month, .day], from: date)
            c.year = cal.component(.year, from: today)
            if let d = cal.date(from: c) { date = d < cal.startOfDay(for: today) ? cal.date(byAdding: .year, value: 1, to: d)! : d }
        }
        // What's left once the date's words are taken out, for reading numbers from
        var rest = text
        if let r = Range(hit.range, in: text) { rest.removeSubrange(r) }
        let restWords = rest.split(separator: " ").map(String.init).filter { !days.contains($0) && !months.contains($0) }
        return (date, restWords)
    }

    /// "Twenty second" → "22nd", "third" → "3rd", as speech sometimes writes them out.
    static func ordinals(_ words: [String]) -> [String] {
        let units = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9]
        let teens = ["tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15,
                     "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30]
        let tens = ["twenty": 20, "thirty": 30]
        let suffix: (Int) -> String = { n in
            let s = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
            return "\(n)\(s)"
        }
        var out: [String] = [], i = 0
        let w = words.map { $0.lowercased() }
        while i < w.count {
            let parts = w[i].split(separator: "-").map(String.init)
            if parts.count == 2, let t = tens[parts[0]], let u = units[parts[1]] { out.append(suffix(t + u)); i += 1; continue }
            if let t = tens[w[i]], i + 1 < w.count, let u = units[w[i + 1]] { out.append(suffix(t + u)); i += 2; continue }
            if let n = units[w[i]] ?? teens[w[i]], i + 1 < w.count, (["of"] + months).contains(w[i + 1]) {
                out.append(suffix(n)); i += 1; continue
            }
            out.append(w[i]); i += 1
        }
        return out
    }

    // MARK: Numbers

    static let small = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                        "seventeen": 17, "eighteen": 18, "nineteen": 19]
    static let tensWords = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    /// Numbers said as digits or words ("12", "twelve", "twenty two"), with the word positions they used.
    /// "one" on its own is left out: it's far more often "this one" than a number.
    static func numbers(_ w: [String]) -> [(value: Int, at: [Int])] {
        var out: [(Int, [Int])] = [], i = 0
        while i < w.count {
            if let n = Int(w[i]) { out.append((n, [i])); i += 1; continue }
            if let t = tensWords[w[i]] {
                if i + 1 < w.count, let u = small[w[i + 1]], u < 10, u > 0 { out.append((t + u, [i, i + 1])); i += 2; continue }
                out.append((t, [i])); i += 1; continue
            }
            if let n = small[w[i]], w[i] != "one" { out.append((n, [i])); i += 1; continue }
            i += 1
        }
        return out
    }
}
