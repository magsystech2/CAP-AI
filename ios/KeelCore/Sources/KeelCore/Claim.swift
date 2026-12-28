import Foundation

/// What a sentence claims, taken apart so that two can be compared: its words, its numbers and days, and what it says is not so.
struct Claim: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        /// A word without its ending, so "costs" and "cost" are one. A number starts with "#".
        var key: String
        /// What a number counts, when that was said.
        var unit: String?
        /// Commas, "and" and "but" start another part of the sentence. A "not" only speaks for its own.
        var clause: Int
        /// Where it is among all the words.
        var place: Int
        var kind: Kind { key.hasPrefix("#") ? .number : Claim.dates.contains(key) ? .date : Claim.spells.contains(key) ? .spell : .word }
        /// Changing one of these changes what was promised.
        var isFact: Bool { kind != .word }
    }
    /// A spell is a length of time, like "a month".
    enum Kind { case word, number, date, spell }

    private(set) var items: [Item] = []
    /// What a "not", "never" or "without" speaks about. Empty text when nothing follows it.
    private(set) var denied: [Item] = []
    /// Every word, small ones too.
    private(set) var all: [String] = []

    private struct Piece { var text: String; var clause: Int; var isMonth: Bool }

    init(_ text: String) {
        let pieces = Self.pieces(text)
        all = pieces.map(\.text)
        var open: (item: Item, soft: Bool)?
        var waiting: Item?
        func deny(_ item: Item) {
            guard let no = waiting else { return }
            var item = item
            if no.clause != item.clause { item = Item(key: "", clause: no.clause, place: no.place) }
            denied.append(item)
            waiting = nil
        }
        func put(_ item: Item) { deny(item); items.append(item) }
        func close() { if let ready = open { open = nil; if !ready.soft { put(ready.item) } } }

        var at = 0
        while at < pieces.count {
            let piece = pieces[at]
            if let (value, unit, used, soft) = Self.number(pieces, from: at) {
                close()
                var item = Item(key: "#" + value, unit: unit, clause: piece.clause, place: at)
                var next = at + used
                if next < pieces.count, let said = Self.units[pieces[next].text], item.unit == nil || item.unit == said {
                    item.unit = said
                    next += 1
                }
                // "This one" counts nothing. "One week" does.
                open = (item, soft && item.unit == nil)
                close()
                at = next
                continue
            }
            if Self.denies(piece.text) {
                if let no = waiting { denied.append(no) }
                waiting = Item(key: "", clause: piece.clause, place: at)
                let next = at + 1 < pieces.count ? pieces[at + 1].text : ""
                if (piece.text == "no" ? Self.idleAfterNo : Self.idleAfterNot).contains(next) { waiting = nil }
            } else if piece.isMonth || !Self.small.contains(piece.text), !(piece.text == "all" && at > 0 && pieces[at - 1].text == "at") {
                put(Item(key: piece.isMonth ? piece.text : Self.spell[piece.text] ?? Self.stem(piece.text), clause: piece.clause, place: at))
            }
            at += 1
        }
        if let no = waiting { denied.append(no) }
    }

    // MARK: Comparing

    /// The most items of this line that a sentence says in the same order.
    func shared(with said: Claim) -> Int {
        var best = [Int](repeating: 0, count: said.items.count + 1)
        for item in items {
            var corner = 0
            for index in said.items.indices {
                let above = best[index + 1]
                best[index + 1] = item.key == said.items[index].key ? corner + 1 : max(above, best[index])
                corner = above
            }
        }
        return best.last ?? 0
    }

    /// Whether the sentence has this item. "Annual" is in "a year", and "$15" in "15", but not in "15 minutes".
    func has(_ item: Item) -> Bool {
        items.contains { $0.key == item.key && ($0.unit == item.unit || $0.unit == nil || item.unit == nil) || $0.unit == item.key }
    }

    /// Items of this line that the sentence doesn't have.
    func lost(in said: Claim) -> [Item] { items.filter { !said.has($0) } }

    /// The same for the light words, which are left out of the items.
    func lostLight(in said: Claim) -> Int { Set(all).intersection(Self.light).subtracting(said.all).count }

    /// Whether the sentence says all of this line, but with another number, day or length of time in it.
    func isChanged(in said: Claim) -> Bool {
        let gone = lost(in: said)
        return !gone.isEmpty && items.contains { !$0.isFact } && gone.allSatisfy { item in item.isFact && said.items.contains { $0.kind == item.kind && !has($0) } }
    }

    /// Whether both say the same things are not so. Only the parts of the sentence that share a word with this line count.
    func deniesTheSame(as said: Claim) -> Bool {
        let clauses = Set(said.items.filter(has).map(\.clause))
        return Set(denied.map(\.key)) == Set(said.denied.filter { clauses.contains($0.clause) }.map(\.key))
    }

    /// Whether everything in this line is said close together, and not picked from all over a long sentence.
    func isTogether(in said: Claim) -> Bool {
        let found = said.items.filter(has), wanted = Set(items.map(\.key)), room = all.count * 3 + 8
        return found.indices.contains { start in
            var left = wanted
            for item in found[start...] {
                guard item.place - found[start].place < room else { return false }
                left.remove(item.key)
                if let unit = item.unit { left.remove(unit) }
                if left.isEmpty { return true }
            }
            return false
        }
    }

    // MARK: Taking apart

    private static func pieces(_ text: String) -> [Piece] {
        var out: [Piece] = [], clause = 0, opens = true
        let text = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "—", with: " , ").replacingOccurrences(of: "–", with: " , ")
        for chunk in text.split(whereSeparator: \.isWhitespace) {
            // "15-minute" is two words. "24/7" stays whole.
            for part in chunk.split(separator: "-") {
                let bare = part.drop { !holds($0) }, end = bare.lastIndex(where: holds).map { bare.index(after: $0) } ?? bare.startIndex
                let word = String(bare[..<end]), low = word.lowercased()
                if !low.isEmpty {
                    if splits.contains(low), out.last?.clause == clause { clause += 1 }
                    let isMonth = (word == "May" || word == "March") && !opens
                    out.append(Piece(text: low.replacingOccurrences(of: ".m", with: "m"), clause: clause, isMonth: isMonth))
                }
                opens = part.last.map { ".!?".contains($0) } ?? false
                if let last = part.last, ",;:.!?…".contains(last) { clause += 1 }
            }
        }
        return out
    }

    private static func holds(_ mark: Character) -> Bool { mark.isLetter || mark.isNumber || mark == "%" || mark.isCurrencySymbol }

    /// A number in figures or in words, what it counts, and how many pieces it took. Soft when it is only "one".
    private static func number(_ pieces: [Piece], from at: Int) -> (value: String, unit: String?, used: Int, soft: Bool)? {
        let first = pieces[at].text
        if first.contains(where: \.isNumber) {
            var body = first.replacingOccurrences(of: ",", with: ""), unit: String?
            if let mark = body.first, mark.isCurrencySymbol { unit = units[String(mark)] ?? String(mark); body.removeFirst() }
            if let mark = body.last, mark.isCurrencySymbol || mark == "%" { unit = units[String(mark)] ?? String(mark); body.removeLast() }
            let digits = body.prefix { $0.isNumber || $0 == "." }, tail = String(body.dropFirst(digits.count))
            guard var value = Double(digits) else { return (first, nil, 1, false) }
            if tail.hasPrefix(":") { return (body.hasSuffix(":00") ? shown(value) : body, unit, 1, false) }
            if tail == "k" { value *= 1000 } else if let known = units[tail] { unit = unit ?? known } else if ["st", "nd", "rd", "th"].contains(tail) { unit = "th" }
            else if !tail.isEmpty { return (first, nil, 1, false) }
            var used = 1
            while at + used < pieces.count, let scale = scales[pieces[at + used].text] { value *= scale; used += 1 }
            return (shown(value), unit, used, false)
        }
        var total = 0.0, now = 0.0, used = 0, room = 100.0
        var index = at
        while index < pieces.count {
            let word = pieces[index].text
            if let value = counts[word], value < room, used == 0 || pieces[index].clause == pieces[at].clause { now += value; room = value >= 20 ? 10 : 0 }
            else if let scale = scales[word], used > 0 || (at > 0 && pieces[at - 1].text == "a") {
                if scale == 100 { now = max(1, now) * 100; room = 100 } else { total += max(1, now) * scale; now = 0; room = 100 }
            } else if word == "and", used > 0, room == 100, index + 1 < pieces.count, counts[pieces[index + 1].text] != nil { index += 1; used += 1; continue }
            else { break }
            index += 1
            used += 1
        }
        return used == 0 ? nil : (shown(total + now), nil, used, used == 1 && first == "one")
    }

    private static func shown(_ value: Double) -> String { value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value) }

    static func denies(_ word: String) -> Bool { no.contains(word) || word.hasSuffix("n't") }

    /// A rough stem. It only has to come out the same for both lines.
    static func stem(_ word: String) -> String {
        var word = word.replacingOccurrences(of: "'s", with: "").replacingOccurrences(of: "'", with: "")
        guard word.count > 3, !word.contains(where: \.isNumber) else { return word }
        if word.count > 4, word.hasSuffix("ies") { word = word.dropLast(3) + "y" }
        else if word.count > 4, ["sses", "shes", "ches", "xes", "zes"].contains(where: word.hasSuffix) { word.removeLast(2) }
        else if word.hasSuffix("s"), !["ss", "us", "is"].contains(where: word.hasSuffix) { word.removeLast() }
        if let end = ["ing", "ed"].first(where: { word.hasSuffix($0) && word.count - $0.count >= 3 }) {
            word.removeLast(end.count)
            if word.hasSuffix("i") { word = word.dropLast() + "y" }
            else if word.count > 3, let last = word.last, !"aeiouylszf".contains(last), word.dropLast().last == last { word.removeLast() }
        }
        if word.count > 3, word.hasSuffix("e") { word.removeLast() }
        return word
    }

    // MARK: Words

    /// Words that carry too little to look for.
    private static let small = Set([
        "the", "a", "an", "to", "of", "for", "it", "its", "it's", "is", "that", "that's", "this", "these", "those", "there", "there's", "here", "here's",
        "i", "i'm", "i've", "i'll", "i'd", "you", "you're", "you've", "you'll", "he", "she", "we", "we're", "we've", "we'll", "they", "they're", "they've",
        "me", "him", "her", "us", "them", "my", "your", "his", "our", "their", "am", "are", "was", "were", "be", "been", "being", "do", "does", "did", "have", "has", "had", "having",
        "will", "would", "shall", "should", "can", "could", "may", "might", "with", "from", "at", "by", "in", "on", "into", "onto", "as", "than", "so", "just", "only", "really", "very", "quite", "also", "too",
        "even", "ever", "actually", "basically", "literally", "well", "now", "ok", "okay", "oh", "hey", "please", "gonna", "going", "some", "any", "what", "what's", "who", "how", "where", "why", "one", "or", "s", "t",
    ]).union(splits).union(light)
    /// These say too little to look for in a brief, but a line that ends with another one is another line.
    static let light: Set<String> = ["like", "about", "mention", "say", "tell", "talk", "show", "let", "let's", "get", "got"]
    /// These begin another part of a sentence.
    private static let splits: Set<String> = ["and", "but", "because", "while", "although", "though", "which", "unless", "until", "when", "if", "then", "plus"]

    /// Also in the other languages LineCut can listen to.
    private static let no: Set<String> = [
        "not", "no", "never", "none", "nothing", "nobody", "neither", "nor", "without", "cannot",
        "dont", "doesnt", "didnt", "isnt", "arent", "wasnt", "werent", "wont", "wouldnt", "shouldnt", "couldnt", "cant", "havent", "hasnt", "hadnt", "aint",
        "nicht", "kein", "keine", "keinen", "keinem", "keiner", "nie", "niemals", "ohne", "nunca", "jamás", "sin", "ningún", "ninguna", "pas", "jamais", "sans", "aucun", "aucune",
        "non", "mai", "senza", "nessun", "nessuna", "não", "sem", "nenhum", "nenhuma",
    ]
    /// "Not only" and "don't forget" say nothing is missing.
    private static let idleAfterNot: Set<String> = ["only", "just", "forget", "miss", "worry", "hesitate", "kidding", "joking", "lying", "wait", "believe", "mention", "help"]
    private static let idleAfterNo: Set<String> = ["matter", "doubt", "wonder", "problem", "worries"]

    private static let counts: [String: Double] = {
        let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        return Dictionary(uniqueKeysWithValues: ones.enumerated().map { ($1, Double($0)) } + tens.enumerated().map { ($1, Double($0 * 10 + 20)) })
    }()
    private static let scales: [String: Double] = ["hundred": 100, "thousand": 1000, "million": 1_000_000, "billion": 1_000_000_000]

    private static let units: [String: String] = {
        let names = ["$": "$ dollar dollars buck bucks usd", "€": "€ euro euros eur", "£": "£ pound pounds quid gbp lb lbs", "₹": "₹ rupee rupees rs inr", "¥": "¥ yen", "cent": "¢ cent cents",
                     "%": "% percent", "second": "sec secs second seconds", "minute": "min mins minute minutes", "hour": "hr hrs hour hours", "day": "day days", "week": "week weeks",
                     "month": "month months", "year": "year years", "am": "am", "pm": "pm", "ml": "ml milliliter milliliters", "liter": "l liter liters litre litres", "gram": "g gram grams",
                     "kg": "kg kilo kilos kilogram kilograms", "mg": "mg milligram milligrams", "ounce": "oz ounce ounces", "mm": "mm millimeter millimeters", "cm": "cm centimeter centimeters",
                     "meter": "m meter meters metre metres", "km": "km kilometer kilometers", "inch": "inch inches", "foot": "ft foot feet", "mile": "mile miles", "x": "x times", "gb": "gb gigabyte gigabytes",
                     "tb": "tb terabyte terabytes", "mb": "mb megabyte megabytes", "degree": "° degree degrees"]
        return Dictionary(uniqueKeysWithValues: names.flatMap { name, said in said.split(separator: " ").map { (String($0), name) } })
    }()

    /// One word for a length of time, however it is said.
    private static let spell = ["annual": "year", "annually": "year", "yearly": "year", "year": "year", "years": "year", "monthly": "month", "month": "month", "months": "month", "weekly": "week", "week": "week", "weeks": "week",
                                "daily": "day", "day": "day", "days": "day", "hourly": "hour", "hour": "hour", "hours": "hour", "minute": "minute", "minutes": "minute"]
    private static let spells = Set(spell.values)
    private static let dates: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tonight", "tomorrow", "yesterday",
                                             "january", "february", "march", "april", "may", "jun", "june", "july", "august", "september", "october", "november", "december"].reduce(into: []) { $0.insert(stem($1)) }
}
