import Foundation

/// A set asked for in plain words, such as "12 canciones de house entre 125 y
/// 135 bpm, subiendo de energía, minuto y medio cada una", turned into
/// conditions the set builder can work with.
///
/// Read with fixed rules, on the device: numbers with their units, the words
/// DJs use for the shape of a set, and the genres and tags of the library.
/// Spanish and English.
public struct SetRequest: Equatable, Sendable {
    /// How the energy moves through the set.
    public enum Shape: String, Sendable {
        case rising, falling, steady, arc
    }

    /// How many tracks.
    public var count: Int?
    /// How long the whole set should last.
    public var totalMinutes: Double?
    public var minimumBPM: Double?
    public var maximumBPM: Double?
    /// Genres of the library the tracks may be of, as the library spells them.
    public var genres: [String] = []
    /// Genres of the library that must not appear.
    public var excludedGenres: [String] = []
    /// Genres that were asked for and that no track of the library carries.
    public var missingGenres: [String] = []
    /// Tags of the library: a track must carry at least one.
    public var tags: [String] = []
    /// Tags asked for with "#" that the library does not have.
    public var missingTags: [String] = []
    public var shape: Shape?
    /// How intense, 0 (calm) … 1 (the most intense of the library).
    public var level: Double?
    /// The longest each track may sound, in seconds.
    public var secondsPerTrack: Double?

    public init() {}

    /// Nothing was understood.
    public var isEmpty: Bool { self == SetRequest() }

    // MARK: - Reading

    enum Token: Equatable {
        case number(Double)
        case word(String)
        case dash, slash
        /// The end of a sentence or of a part of it.
        case stop
    }

    public static func parse(_ text: String, genres libraryGenres: [String] = [], tags libraryTags: [String] = []) -> SetRequest {
        let read = tokens(of: text)
        var request = SetRequest()
        readNumbers(read, into: &request)
        readShape(read, into: &request)
        readLabels(read, genres: libraryGenres, tags: libraryTags, into: &request)
        return request
    }

    // MARK: Tokens

    static func tokens(of text: String) -> [Token] {
        var source = text.replacingOccurrences(of: "½", with: " 1/2 ")
        source = Library.folded(source).lowercased()
        source = source.replacingOccurrences(of: "c/u", with: " cada ")
        let characters = Array(source)
        func isDigit(_ index: Int) -> Bool {
            index < characters.count && characters[index].isASCII && characters[index].isNumber
        }

        var result: [Token] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if isDigit(index) {
                var digits = ""
                while isDigit(index) {
                    digits.append(characters[index])
                    index += 1
                }
                var value = Double(digits) ?? 0
                let separator: Character? = index < characters.count ? characters[index] : nil
                if separator == "." || separator == ",", isDigit(index + 1) {
                    // 1,5 or 1.5
                    var fraction = ""
                    var probe = index + 1
                    while isDigit(probe) {
                        fraction.append(characters[probe])
                        probe += 1
                    }
                    if fraction.count <= 2 {
                        value += (Double(fraction) ?? 0) / (fraction.count == 1 ? 10 : 100)
                        index = probe
                    }
                } else if separator == ":", isDigit(index + 1), isDigit(index + 2) {
                    // 1:30
                    let seconds = Double(String(characters[(index + 1)...(index + 2)])) ?? 0
                    result.append(.number(value + seconds / 60))
                    result.append(.word("min"))
                    index += 3
                    continue
                }
                result.append(.number(value))
            } else if character.isLetter || character == "#" {
                var word = ""
                while index < characters.count,
                      characters[index].isLetter || characters[index].isNumber || characters[index] == "&"
                        || (word.isEmpty && characters[index] == "#") {
                    word.append(characters[index])
                    index += 1
                }
                result.append(.word(word))
            } else {
                switch character {
                case "-", "–", "—": result.append(.dash)
                case "/": result.append(.slash)
                case ".", ",", ";", "\n", "!", "?", ":":
                    if result.last != .stop { result.append(.stop) }
                default: break
                }
                index += 1
            }
        }
        return fractions(numberWords(result))
    }

    private static let numbers: [String: Double] = [
        "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10,
        "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciseis": 16, "diecisiete": 17,
        "dieciocho": 18, "diecinueve": 19, "veinte": 20, "veinticinco": 25, "treinta": 30, "cuarenta": 40,
        "cincuenta": 50, "sesenta": 60, "noventa": 90,
        "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "eighteen": 18,
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "ninety": 90,
    ]
    private static let ones: Set<String> = ["un", "una", "uno", "one", "a", "an"]
    private static let halves: Set<String> = ["medio", "media", "half"]

    /// "doce canciones", "una hora", "media hora".
    private static func numberWords(_ tokens: [Token]) -> [Token] {
        var result: [Token] = []
        var index = 0
        while index < tokens.count {
            defer { index += 1 }
            guard case .word(let word) = tokens[index] else {
                result.append(tokens[index])
                continue
            }
            if let value = numbers[word] {
                result.append(.number(value))
                continue
            }
            var next = index + 1
            if halves.contains(word) {
                // "half an hour"
                if next < tokens.count, case .word(let filler) = tokens[next], ["a", "an", "un", "una"].contains(filler) {
                    next += 1
                }
                if next < tokens.count, case .word(let unit) = tokens[next], timeScale(unit) != nil {
                    result.append(.number(0.5))
                    index = next - 1
                    continue
                }
            }
            if ones.contains(word), next < tokens.count, case .word(let unit) = tokens[next],
               timeScale(unit) != nil || isLike(unit, countWords) {
                result.append(.number(1))
                continue
            }
            result.append(tokens[index])
        }
        return result
    }

    /// "1 1/2" and "3/4".
    private static func fractions(_ tokens: [Token]) -> [Token] {
        var result: [Token] = []
        var index = 0
        while index < tokens.count {
            if index + 2 < tokens.count, case .number(let top) = tokens[index], tokens[index + 1] == .slash,
               case .number(let bottom) = tokens[index + 2], bottom > 0, top < bottom {
                var value = top / bottom
                if case .number(let whole)? = result.last {
                    result.removeLast()
                    value += whole
                }
                result.append(.number(value))
                index += 3
            } else {
                result.append(tokens[index])
                index += 1
            }
        }
        return result
    }

    // MARK: Numbers

    private static let countWords = [
        "canciones", "cancion", "temas", "tema", "tracks", "track", "songs", "song", "pistas", "pista", "rolas",
        "rola", "temazos", "exitos", "hits",
    ]
    private static let bpmWords: Set<String> = ["bpm", "bpms", "ppm", "pulsaciones"]
    private static let perWords: Set<String> = ["cada", "each", "per"]
    private static let totalWords: Set<String> = [
        "set", "sesion", "session", "total", "dure", "durar", "duracion", "long", "lasting", "mezcla",
    ]
    private static let rangeWords: Set<String> = ["y", "a", "and", "to", "hasta", "o", "or"]
    private static let mostWords: Set<String> = [
        "menos", "maximo", "max", "hasta", "under", "below", "most", "debajo", "pase", "pasar", "pasen", "exceda",
        "supere", "superar",
    ]
    private static let leastWords: Set<String> = [
        "mas", "minimo", "min", "desde", "sobre", "arriba", "over", "above", "least", "more",
    ]
    private static let negations: Set<String> = ["no", "sin", "not", "never", "nunca", "ni"]

    /// Seconds in one of the unit, if the word is a unit of time.
    private static func timeScale(_ word: String) -> Double? {
        switch word {
        case "min", "mins", "minuto", "minutos", "minute", "minutes": 60
        case "seg", "segs", "segundo", "segundos", "sec", "secs", "second", "seconds": 1
        case "h", "hr", "hrs", "hora", "horas", "hour", "hours": 3600
        default: nil
        }
    }

    /// The same word, give or take a typing slip.
    static func isLike(_ word: String, _ list: [String]) -> Bool {
        if list.contains(word) { return true }
        guard word.count >= 6 else { return false }
        return list.contains { $0.count >= 6 && distance(word, $0) <= 1 }
    }

    /// Letters to add, remove or change to turn one word into the other.
    private static func distance(_ first: String, _ second: String) -> Int {
        let a = Array(first), b = Array(second)
        guard abs(a.count - b.count) <= 2 else { return 3 }
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var previous = row[0]
            row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let above = row[j]
                row[j] = min(previous + (a[i - 1] == b[j - 1] ? 0 : 1), row[j] + 1, row[j - 1] + 1)
                previous = above
            }
        }
        return row[b.count]
    }

    private static func wordAt(_ tokens: [Token], _ index: Int) -> String? {
        guard tokens.indices.contains(index), case .word(let word) = tokens[index] else { return nil }
        return word
    }

    /// The words of the part of the sentence that token `index` is in.
    private static func clause(_ tokens: [Token], around index: Int) -> [String] {
        var start = index, end = index
        while start > 0, tokens[start - 1] != .stop { start -= 1 }
        while end + 1 < tokens.count, tokens[end + 1] != .stop { end += 1 }
        return (start...end).compactMap { wordAt(tokens, $0) }
    }

    /// Up to `limit` words just before token `index`, in the same part of the sentence.
    private static func wordsBefore(_ tokens: [Token], _ index: Int, limit: Int) -> [String] {
        var result: [String] = []
        var probe = index - 1
        while probe >= 0, tokens[probe] != .stop, result.count < limit {
            if let found = wordAt(tokens, probe) { result.append(found) }
            probe -= 1
        }
        return result
    }

    /// Where the word for "tracks" is, if it comes within a few words of
    /// token `start` with nothing but words in between.
    private static func countNoun(_ tokens: [Token], after start: Int) -> Int? {
        var probe = start
        while probe < tokens.count, probe - start < 4, let found = wordAt(tokens, probe) {
            if isLike(found, countWords) { return probe }
            if timeScale(found) != nil || bpmWords.contains(found) || perWords.contains(found) { return nil }
            probe += 1
        }
        return nil
    }

    private static func readNumbers(_ tokens: [Token], into request: inout SetRequest) {
        var index = 0
        while index < tokens.count {
            guard case .number(let first) = tokens[index] else {
                index += 1
                continue
            }
            var value = first
            var low: Double?
            var next = index + 1
            // "125-135", "entre 125 y 135"
            if next + 1 < tokens.count, case .number(let second) = tokens[next + 1], second > first {
                let joins = tokens[next] == .dash || wordAt(tokens, next).map { rangeWords.contains($0) } == true
                if joins {
                    low = first
                    value = second
                    next += 2
                }
            }
            let unit = wordAt(tokens, next)

            if let unit, bpmWords.contains(unit) {
                if let low {
                    request.minimumBPM = low
                    request.maximumBPM = value
                } else {
                    let before = Set(wordsBefore(tokens, index, limit: 5))
                    let denied = !before.isDisjoint(with: negations)
                    let most = !before.isDisjoint(with: mostWords)
                    let least = !before.isDisjoint(with: leastWords)
                    if most || (least && denied) {
                        request.maximumBPM = value
                    } else if least {
                        request.minimumBPM = value
                    } else {
                        // "a 128 bpm": what can be matched to it without anyone noticing.
                        request.minimumBPM = (value * 0.97).rounded()
                        request.maximumBPM = (value * 1.03).rounded()
                    }
                }
                index = next + 1
            } else if let unit, isLike(unit, countWords) {
                request.count = min(max(Int(value.rounded()), 1), 200)
                index = next + 1
            } else if let unit, let scale = timeScale(unit) {
                var seconds = value * scale
                var after = next + 1
                // "una hora y media"
                if let joiner = wordAt(tokens, after), joiner == "y" || joiner == "and" {
                    var probe = after + 1
                    if let filler = wordAt(tokens, probe), filler == "a" || filler == "un" { probe += 1 }
                    if let half = wordAt(tokens, probe), halves.contains(half) {
                        seconds += scale / 2
                        after = probe + 1
                    }
                }
                let words = clause(tokens, around: index)
                var isPerTrack = !perWords.isDisjoint(with: words)
                if let por = words.firstIndex(of: "por"), por + 1 < words.count, isLike(words[por + 1], countWords) {
                    isPerTrack = true
                }
                if !isPerTrack, !totalWords.isDisjoint(with: words) || seconds >= 600 {
                    request.totalMinutes = seconds / 60
                } else {
                    request.secondsPerTrack = max(seconds, 20)
                }
                index = after
            } else if let unit, perWords.contains(unit) {
                // "1 1/2 cada canción": minutes, unless it can only be seconds.
                request.secondsPerTrack = max(value <= 10 ? value * 60 : value, 20)
                index = next + 1
            } else if low == nil, let noun = countNoun(tokens, after: next) {
                // "12 house tracks": the noun comes a few words later.
                request.count = min(max(Int(value.rounded()), 1), 200)
                index = noun + 1
            } else if let low, (60...220).contains(low), (60...220).contains(value) {
                // Two tempos need no "bpm" after them.
                request.minimumBPM = low
                request.maximumBPM = value
                index = next
            } else {
                index = next
            }
        }
    }

    // MARK: Shape

    private static let risingWords: Set<String> = [
        "subiendo", "subir", "suba", "sube", "suban", "subida", "creciendo", "crecer", "crezca", "ascendente",
        "aumentando", "aumente", "aumentar", "crescendo", "rising", "rise", "build", "building", "builds",
        "increasing", "increase", "ramp", "escalando",
    ]
    private static let fallingWords: Set<String> = [
        "bajando", "bajar", "baje", "descendente", "decreciendo", "disminuyendo", "falling", "decreasing",
        "cooldown", "winding", "enfriando", "enfriar",
    ]
    private static let steadyWords: Set<String> = [
        "mantener", "mantenga", "mantengas", "manten", "mantiene", "constante", "pareja", "parejo", "estable",
        "steady", "constant", "flat", "plana", "sostenida", "sostener", "maintain", "keep", "consistent",
    ]
    private static let arcWords: Set<String> = ["pico", "climax", "arco", "peak", "curva"]
    private static let highWords: Set<String> = [
        "alta", "arriba", "intensa", "intenso", "fuerte", "potente", "maxima", "high", "hard", "hype", "prendida",
        "prendido", "explosiva", "energetic", "energetica", "energetico", "energeticas", "bangers", "pesada", "mucha",
    ]
    private static let lowWords: Set<String> = [
        "tranquila", "tranquilo", "tranquilas", "suave", "suaves", "chill", "relajada", "relajado", "relajante",
        "calmada", "calm", "soft", "mellow", "lounge", "baja", "fondo", "background", "low",
    ]

    private static func readShape(_ tokens: [Token], into request: inout SetRequest) {
        let list = tokens.compactMap { token -> String? in
            if case .word(let word) = token { return word }
            return nil
        }
        let words = Set(list)
        let text = " " + list.joined(separator: " ") + " "
        func says(_ phrases: [String]) -> Bool { phrases.contains { text.contains(" " + $0 + " ") } }

        if says(["de menos a mas", "menos a mas", "low to high", "warm up"]) || !words.isDisjoint(with: risingWords) {
            request.shape = .rising
        } else if says(["de mas a menos", "mas a menos", "high to low", "cool down", "wind down"])
            || !words.isDisjoint(with: fallingWords) {
            request.shape = .falling
        } else if !words.isDisjoint(with: arcWords) {
            request.shape = .arc
        } else if !words.isDisjoint(with: steadyWords) {
            request.shape = .steady
        }

        // A level only means something when the set is not a ramp.
        guard request.shape == nil || request.shape == .steady else { return }
        if !words.isDisjoint(with: highWords) {
            request.level = 0.85
        } else if !words.isDisjoint(with: lowWords) {
            request.level = 0.2
        }
    }

    // MARK: Genres and tags

    /// Other spellings of the same genre.
    private static let aliases: [String: String] = [
        "tecno": "techno", "tekno": "techno", "regueton": "reggaeton", "reggeton": "reggaeton",
        "reggaeton": "reggaeton", "reguetton": "reggaeton", "electronica": "electronic", "electronico": "electronic",
        "hiphop": "hip", "latina": "latin", "latino": "latin", "latinos": "latin", "latinas": "latin", "rnb": "r&b",
        "dnb": "drum", "kpop": "pop", "roc": "rock", "cumbias": "cumbia", "salsas": "salsa", "baladas": "balada",
        "rancheras": "ranchera", "corridos": "corrido", "boleros": "bolero", "merengues": "merengue",
        "bachatas": "bachata", "vallenatos": "vallenato", "pasillos": "pasillo",
    ]
    /// Genres people ask for, to tell when the library has none of one.
    private static let knownGenres: Set<String> = [
        "techno", "house", "trance", "reggaeton", "salsa", "merengue", "bachata", "cumbia", "rock", "pop", "rap",
        "trap", "edm", "electronic", "disco", "funk", "dembow", "dubstep", "soul", "jazz", "reggae", "vallenato",
        "electro", "afrobeat", "country", "metal", "indie", "punk", "ska", "corrido", "bolero", "ranchera", "tango",
        "latin", "r&b", "blues", "balada", "minimal", "hardstyle", "pasillo",
    ]
    /// Words that are part of asking, never the name of a genre or a tag.
    private static let plainWords: Set<String> = [
        "de", "en", "la", "el", "los", "las", "y", "and", "the", "of", "del", "a", "con", "music", "musica", "para",
        "por", "que", "q", "no", "mas", "other", "otros", "otro", "unknown", "desconocido", "various", "varios",
        "mix", "set", "dj", "energia", "energy", "genero", "genre", "ser", "puede", "quiero", "pon", "pongas",
        "want", "play", "with", "to", "for", "in", "on", "un", "una", "me", "te", "se", "es", "al", "o", "or", "ni",
        "sin", "bpm", "ritmo", "tempo", "lista", "nada", "solo", "only", "tipo", "estilo", "style",
    ]
    private static let functionWords: Set<String> = plainWords.union(risingWords).union(fallingWords)
        .union(steadyWords).union(arcWords).union(highWords).union(lowWords).union(perWords).union(totalWords)
        .union(mostWords).union(leastWords).union(countWords).union(halves).union(ones)
    private static let refusals: Set<String> = [
        "sin", "without", "excepto", "except", "nada", "ni", "no", "not", "evita", "evitar", "avoid",
    ]

    private static let wanting: Set<String> = ["falte", "falten", "falta", "olvides", "forget", "missing"]

    /// The words of a genre or tag as they are compared.
    static func labelWords(_ name: String) -> [String] {
        var words: [String] = []
        var current = ""
        for character in Library.folded(name).lowercased() {
            if character.isLetter || character.isNumber || character == "&" {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.map { aliases[$0] ?? $0 }
    }

    private static func readLabels(
        _ tokens: [Token], genres libraryGenres: [String], tags libraryTags: [String], into request: inout SetRequest
    ) {
        // The words in order, each with the part of the sentence it is in.
        var words: [(text: String, clause: Int, isTag: Bool)] = []
        var clause = 0
        for token in tokens {
            switch token {
            case .stop: clause += 1
            case .word(let word):
                let isTag = word.hasPrefix("#")
                let bare = isTag ? String(word.dropFirst()) : word
                if !bare.isEmpty { words.append((aliases[bare] ?? bare, clause, isTag)) }
            default: break
            }
        }
        var taken = Set<Int>()

        func isRefused(_ position: Int) -> Bool {
            var probe = position - 1
            while probe >= 0, position - probe <= 3, words[probe].clause == words[position].clause {
                // "que no falte salsa" asks for it.
                if wanting.contains(words[probe].text) { return false }
                if refusals.contains(words[probe].text) { return true }
                probe -= 1
            }
            return false
        }
        /// Where the phrase stands in the words, if nothing there is taken yet.
        func positions(of phrase: [String]) -> [Int] {
            guard !phrase.isEmpty, words.count >= phrase.count else { return [] }
            var found: [Int] = []
            for start in 0...(words.count - phrase.count) {
                let range = start..<(start + phrase.count)
                if range.allSatisfy({ !taken.contains($0) && words[$0].text == phrase[$0 - start] }) {
                    found.append(start)
                }
            }
            return found
        }
        func add(_ name: String, to list: inout [String]) {
            if !list.contains(name) { list.append(name) }
        }

        // Tags written with "#".
        for (position, word) in words.enumerated() where word.isTag {
            taken.insert(position)
            if let tag = libraryTags.first(where: { labelWords($0).joined() == word.text }) {
                add(tag, to: &request.tags)
            } else {
                add(word.text, to: &request.missingTags)
            }
        }

        // Whole names first, the longest first: "tech house" is not "house".
        let named = libraryGenres.filter { !$0.isEmpty }.map { (name: $0, words: labelWords($0)) }
            .filter { !$0.words.isEmpty }
            .sorted { ($0.words.count, $1.name) > ($1.words.count, $0.name) }
        for genre in named where genre.words.count > 1 {
            for start in positions(of: genre.words) {
                for offset in 0..<genre.words.count { taken.insert(start + offset) }
                if isRefused(start) {
                    add(genre.name, to: &request.excludedGenres)
                } else {
                    add(genre.name, to: &request.genres)
                }
            }
        }
        // Then one word of a name: "house" brings "Deep House" too.
        for position in words.indices where !taken.contains(position) {
            let word = words[position].text
            guard !functionWords.contains(word) else { continue }
            let matches = named.filter { $0.words.contains(word) }
            if !matches.isEmpty {
                taken.insert(position)
                for genre in matches {
                    if isRefused(position) {
                        add(genre.name, to: &request.excludedGenres)
                    } else {
                        add(genre.name, to: &request.genres)
                    }
                }
            } else if knownGenres.contains(word), !isRefused(position) {
                taken.insert(position)
                add(word, to: &request.missingGenres)
            }
        }
        request.genres.removeAll { request.excludedGenres.contains($0) }

        // Tags named without "#".
        for tag in libraryTags {
            let phrase = labelWords(tag)
            guard !phrase.isEmpty, phrase.joined().count >= 3 else { continue }
            if phrase.count == 1, functionWords.contains(phrase[0]) { continue }
            for start in positions(of: phrase) where !isRefused(start) {
                for offset in 0..<phrase.count { taken.insert(start + offset) }
                add(tag, to: &request.tags)
            }
        }
    }
}
