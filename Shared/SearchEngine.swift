import Foundation

/// Clean-room tokenizer reproducing the CJK single-character + ASCII word segmentation
/// approach with added CJK bigram weighting for sharper recall precision.
public enum TiMaiTokenizer {
    public static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)
    }

    public static func isASCIIAlphaNum(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    /// Lowercased normalized characters (CJK + ASCII alphanumerics only) for LCS comparison.
    public static func normalizeForMatch(_ text: String) -> [Character] {
        var result: [Character] = []
        result.reserveCapacity(text.count)
        for ch in text.lowercased() {
            if let s = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 {
                if isCJK(s) || isASCIIAlphaNum(s) {
                    result.append(ch)
                }
            }
        }
        return result
    }

    /// Tokenizes text into CJK unigrams, CJK bigrams (tagged), and ASCII alphanumeric words.
    public static func tokenize(_ text: String, includeBigrams: Bool = true) -> [String] {
        var tokens: [String] = []
        var asciiBuf = ""
        var prevCJK: Character?

        func flushASCII() {
            if !asciiBuf.isEmpty {
                tokens.append(asciiBuf)
                asciiBuf = ""
            }
        }

        for scalar in text.lowercased().unicodeScalars {
            if isASCIIAlphaNum(scalar) {
                prevCJK = nil
                asciiBuf.append(Character(scalar))
            } else if isCJK(scalar) {
                flushASCII()
                let ch = Character(scalar)
                tokens.append(String(ch))
                if includeBigrams, let prev = prevCJK {
                    tokens.append("\(prev)\(ch)")
                }
                prevCJK = ch
            } else {
                flushASCII()
                prevCJK = nil
            }
        }
        flushASCII()
        return tokens
    }
}

/// Two-stage offline search engine:
/// 1) Inverted index candidate recall (fast across tens of thousands of questions)
/// 2) Space-optimized LCS fuzzy re-ranking resilient to OCR typos & missing punctuation
public final class SearchEngine {
    private struct Entry {
        let item: QuestionItem
        let bankTitle: String
        let normalizedQuestion: [Character]
        let normalizedString: String
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var invertedIndex: [String: [Int]] = [:]

    public init() {}

    public var indexedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public func rebuild(banks: [QuestionBank], questions: [QuestionItem]) {
        let titleMap = Dictionary(uniqueKeysWithValues: banks.map { ($0.tid, $0.title) })
        var newEntries: [Entry] = []
        newEntries.reserveCapacity(questions.count)
        var newIndex: [String: [Int]] = [:]

        for (idx, q) in questions.enumerated() {
            let normChars = TiMaiTokenizer.normalizeForMatch(q.question)
            let normStr = String(normChars)
            newEntries.append(Entry(
                item: q,
                bankTitle: titleMap[q.tid] ?? "未知题库",
                normalizedQuestion: normChars,
                normalizedString: normStr
            ))
            let uniqueTokens = Set(TiMaiTokenizer.tokenize(q.question, includeBigrams: true))
            for tok in uniqueTokens {
                newIndex[tok, default: []].append(idx)
            }
        }

        lock.lock()
        self.entries = newEntries
        self.invertedIndex = newIndex
        lock.unlock()
    }

    public func search(query: String, allowedBankIDs: Set<String>? = nil, topN: Int = 5) -> [SearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        let queryNormChars = TiMaiTokenizer.normalizeForMatch(trimmed)
        let queryNormStr = String(queryNormChars)
        guard !queryNormChars.isEmpty else { return [] }

        let tokens = Set(TiMaiTokenizer.tokenize(trimmed, includeBigrams: true))
        guard !tokens.isEmpty else { return [] }

        lock.lock()
        let localEntries = self.entries
        let localIndex = self.invertedIndex
        lock.unlock()

        guard !localEntries.isEmpty else { return [] }

        // Stage 1: Inverted index scoring (bigrams get extra weight)
        var candidateScores: [Int: Int] = [:]
        for tok in tokens {
            guard let postings = localIndex[tok] else { continue }
            let weight = tok.count >= 2 ? 3 : 1
            for idx in postings {
                let bankID = localEntries[idx].item.tid
                if let allowed = allowedBankIDs, !allowed.isEmpty, !allowed.contains(bankID) {
                    continue
                }
                candidateScores[idx, default: 0] += weight
            }
        }

        // Also boost direct substring hits when index missed short queries
        if candidateScores.count < 10 && queryNormStr.count <= 24 {
            for (idx, entry) in localEntries.enumerated() {
                if let allowed = allowedBankIDs, !allowed.isEmpty, !allowed.contains(entry.item.tid) {
                    continue
                }
                if entry.normalizedString.contains(queryNormStr) {
                    candidateScores[idx, default: 0] += 10
                }
            }
        }

        let topCandidates = candidateScores
            .sorted { $0.value > $1.value }
            .prefix(80)
            .map { $0.key }

        // Stage 2: Exact LCS similarity re-ranking
        var matches: [SearchMatch] = []
        matches.reserveCapacity(min(topCandidates.count, topN))

        let qLen = Double(max(1, queryNormChars.count))
        for idx in topCandidates {
            let entry = localEntries[idx]
            let cLen = Double(max(1, entry.normalizedQuestion.count))
            let lcsLen = Self.lcsLength(queryNormChars, entry.normalizedQuestion)
            let contains = entry.normalizedString.contains(queryNormStr)
            let score = 0.65 * (Double(lcsLen) / qLen)
                + 0.25 * (Double(lcsLen) / cLen)
                + (contains ? 0.10 : 0.0)
            if score >= 0.22 || (lcsLen >= 2 && contains) {
                matches.append(SearchMatch(item: entry.item, bankTitle: entry.bankTitle, score: min(1.0, score)))
            }
        }

        matches.sort { $0.score > $1.score }
        return Array(matches.prefix(max(1, topN)))
    }

    /// Space-optimized O(min(m, n)) LCS length calculation.
    public static func lcsLength(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty && !b.isEmpty else { return 0 }
        // Cap extremely long OCR blobs to preserve snappy latency
        let x = a.count <= 240 ? a : Array(a.prefix(240))
        let y = b.count <= 240 ? b : Array(b.prefix(240))
        if x.count < y.count {
            return lcsLength(y, x)
        }
        var prev = [Int](repeating: 0, count: y.count + 1)
        var curr = [Int](repeating: 0, count: y.count + 1)
        for i in 0..<x.count {
            let xi = x[i]
            for j in 0..<y.count {
                if xi == y[j] {
                    curr[j + 1] = prev[j] + 1
                } else {
                    curr[j + 1] = max(prev[j + 1], curr[j])
                }
            }
            swap(&prev, &curr)
        }
        return prev[y.count]
    }
}
