import Foundation

/// The manual that ships inside the app: chapters of step-by-step topics and
/// a list of frequent questions. The words live in one file per language
/// (manual.es.json, manual.en.json…), so they can be corrected or
/// translated without touching the code.
struct Manual: Decodable {
    struct Chapter: Decodable, Identifiable, Hashable {
        var id: String
        /// Name of an SF Symbol.
        var icon: String
        var title: String
        var summary: String
        var topics: [Topic]
    }

    struct Topic: Decodable, Hashable {
        var title: String
        var intro: String?
        var steps: [String]
        var example: String?
        var tips: [String]?
        var warning: String?

        /// Everything the topic says, for searching.
        var text: String {
            ([title, intro ?? "", example ?? "", warning ?? ""] + steps + (tips ?? [])).joined(separator: " ")
        }
    }

    struct Question: Decodable, Hashable {
        var q: String
        var a: String
    }

    var chapters: [Chapter]
    var faq: [Question]

    /// The manual in the user's language, or in Spanish, the language it is
    /// written in, when there is no translation yet.
    static let shared: Manual = {
        let wanted = Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "es"
        for language in [wanted, "es"] {
            if let url = Bundle.main.url(forResource: "manual.\(language)", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let manual = try? JSONDecoder().decode(Manual.self, from: data) {
                return manual
            }
        }
        return Manual(chapters: [], faq: [])
    }()

    func chapter(_ id: String) -> Chapter? {
        chapters.first { $0.id == id }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Topics and questions that contain every word of `query`, ignoring
    /// capitals and accents.
    func search(_ query: String) -> (topics: [(chapter: Chapter, topic: Topic)], questions: [Question]) {
        let words = Self.folded(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return ([], []) }
        func matches(_ text: String) -> Bool {
            let haystack = Self.folded(text)
            return words.allSatisfy { haystack.contains($0) }
        }
        var topics: [(chapter: Chapter, topic: Topic)] = []
        for chapter in chapters {
            for topic in chapter.topics where matches(chapter.title + " " + topic.text) {
                topics.append((chapter, topic))
            }
        }
        return (topics, faq.filter { matches($0.q + " " + $0.a) })
    }
}
