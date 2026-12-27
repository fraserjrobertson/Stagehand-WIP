import Foundation

/// What an utterance asks for, read against a learned pack and what's on the surface. Language-level only:
/// negation, quantifiers and pointing words are English grammar, not knowledge of any app.
public struct Request: Sendable {
    public var requested: [Capability] = []
    public var excluded: [Capability] = []
    /// Name-like words heard (possessives, capitalised words), lowercased.
    public var names: [[String]] = []
    public var explicitAny = false
    /// "this", "this one", "that one", "selected", "current", "here".
    public var deictic = false
    public var tokens: [String] = []
}

public enum Words {
    /// Lowercased words, apostrophes kept ("alex's"), curly quotes straightened.
    public static func tokens(_ s: String) -> [String] {
        s.replacingOccurrences(of: "’", with: "'").lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    /// A word without a possessive ending: "alex's" → "alex".
    public static func base(_ w: String) -> String {
        w.hasSuffix("'s") ? String(w.dropLast(2)) : w
    }

    static func contains(_ hay: [String], _ needle: [String]) -> Int? {
        guard !needle.isEmpty, hay.count >= needle.count else { return nil }
        for i in 0...(hay.count - needle.count) where Array(hay[i..<(i + needle.count)]) == needle { return i }
        return nil
    }

    static let negators: Set<String> = ["don't", "dont", "not", "never", "no", "without", "won't", "shouldn't", "mustn't", "can't"]
    static let quantifiers: Set<String> = ["any", "anyone", "whichever", "whatever"]
    static let pointers: Set<String> = ["this", "that", "selected", "current", "here", "highlighted"]
    /// Contractions and pronouns with "'s" that aren't owners.
    static let notOwners: Set<String> = ["it's", "that's", "what's", "let's", "here's", "there's", "he's", "she's", "who's", "where's", "one's"]
}

public enum Interpreter {
    public static func read(_ text: String, pack: Pack) -> Request {
        var r = Request()
        r.tokens = Words.tokens(text).map(Words.base)
        let clean = text.replacingOccurrences(of: "’", with: "'")
        // Clauses: negation applies within its own clause ("show the history, but don't send it")
        let clauseTexts = clean.components(separatedBy: CharacterSet(charactersIn: ",.;!?"))
            .flatMap { $0.components(separatedBy: " but ") }
            .flatMap { $0.components(separatedBy: " then ") }
        var firstAt: [String: Int] = [:]
        var position = 0
        for clause in clauseTexts {
            let raw = Words.tokens(clause)
            let toks = raw.map(Words.base)
            let negated = raw.contains { Words.negators.contains($0) } || Words.contains(raw, ["do", "not"]) != nil
            for cap in pack.capabilities {
                let phrases = (cap.cues + [cap.control]).map { Words.tokens($0).map(Words.base) }
                guard let at = phrases.compactMap({ Words.contains(toks, $0) }).min() else { continue }
                if negated {
                    if !r.excluded.contains(cap) { r.excluded.append(cap) }
                } else if !r.requested.contains(cap) {
                    r.requested.append(cap)
                    firstAt[cap.name] = position + at
                }
            }
            position += toks.count
        }
        r.requested.sort { (firstAt[$0.name] ?? 0) < (firstAt[$1.name] ?? 0) }
        r.explicitAny = r.tokens.contains { Words.quantifiers.contains($0) }
        r.deictic = Words.tokens(text).contains { Words.pointers.contains($0) }
        r.names = names(in: clean, pack: pack)
        return r
    }

    /// Runs of name-like words: a possessive ("alex's", "alex chen's") or capitalised words that aren't the
    /// first word of a sentence and aren't the pack's own words.
    static func names(in text: String, pack: Pack) -> [[String]] {
        let packWords = Set(pack.capabilities.flatMap { ($0.cues + [$0.control]).flatMap(Words.tokens) })
        var runs: [[String]] = [], run: [String] = []
        var sentenceStart = true
        var word = ""
        var previous = ""
        // A possessive after a determiner is a thing, not a person: "any record's", "the form's"
        let determiners: Set<String> = ["any", "the", "a", "an", "this", "that", "each", "every", "whichever", "which", "its", "their", "our", "my", "your"]
        func flushWord() {
            guard !word.isEmpty else { return }
            let w = word.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            word = ""
            guard !w.isEmpty else { return }
            let lower = w.lowercased()
            let capital = w.first?.isUppercase == true && !sentenceStart && lower != "i"
            let owner = lower.hasSuffix("'s") && !Words.notOwners.contains(lower) && !(run.isEmpty && determiners.contains(previous))
            defer { previous = lower }
            if (capital || owner) && !packWords.contains(Words.base(lower)) {
                run.append(Words.base(lower))
                if owner { runs.append(run); run = [] }
            } else if !run.isEmpty {
                runs.append(run); run = []
            }
            sentenceStart = false
        }
        for ch in text.replacingOccurrences(of: "’", with: "'") {
            if ch.isLetter || ch.isNumber || ch == "'" { word.append(ch); continue }
            flushWord()
            if ".!?".contains(ch) { sentenceStart = true; if !run.isEmpty { runs.append(run); run = [] } }
            if ",;:".contains(ch), !run.isEmpty { runs.append(run); run = [] }
        }
        flushWord()
        if !run.isEmpty { runs.append(run) }
        return runs
    }
}
