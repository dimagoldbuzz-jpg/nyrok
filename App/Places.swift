import Foundation

struct Country: Decodable {
    let c: String
    let n: String
    let e: String
    let lat: Double
    let lon: Double
    let s: Double
}

struct City: Decodable {
    let n: String
    let e: String
    let c: String
    let lat: Double
    let lon: Double
    let r: Int
    let p: Int
}

final class Places {
    static let shared = Places()

    let countries: [Country]
    let cities: [City]
    private let byCode: [String: Country]
    private let countryWords: [(word: String, code: String)]
    private let cityWords: [String: [City]]
    private static let ambiguous: Set<String> = ["WS", "TV", "IP", "TO", "SO", "NO", "ME", "AS"]
    private static let aliases = [
        "сша": "US", "usa": "US", "united states": "US", "америка": "US", "england": "GB", "англия": "GB", "uk": "GB", "britain": "GB",
        "голландия": "NL", "holland": "NL", "корея": "KR", "korea": "KR", "эмираты": "AE", "дубай": "AE", "uae": "AE",
        "чехия": "CZ", "czech": "CZ", "turkiye": "TR", "türkiye": "TR", "белоруссия": "BY", "hongkong": "HK"
    ]

    private init() {
        func load<T: Decodable>(_ name: String) -> [T] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "map"),
                  let data = try? Data(contentsOf: url) else { return [] }
            return (try? JSONDecoder().decode([T].self, from: data)) ?? []
        }
        countries = load("countries")
        cities = load("cities")
        byCode = Dictionary(countries.map { ($0.c, $0) }, uniquingKeysWith: { first, _ in first })
        countryWords = (countries.flatMap { [($0.n.lowercased(), $0.c), ($0.e.lowercased(), $0.c)] } + Places.aliases.map { ($0.key, $0.value) })
            .sorted { $0.0.count > $1.0.count }
        var words: [String: [City]] = [:]
        for city in cities where city.r <= 7 {
            let short = city.n.components(separatedBy: "-на-")[0]
            for word in Set([city.n, city.e, short].map(Places.plain)) where word.count > 3 || (word.count == 3 && city.r <= 2) { words[word, default: []].append(city) }
        }
        cityWords = words
    }

    func country(_ code: String?) -> Country? { code.flatMap { byCode[$0] } }

    func city(_ name: String?, in code: String?) -> City? {
        guard let name else { return nil }
        return cityWords[Places.plain(name)]?.first { $0.c == code }
    }

    func locate(_ name: String) -> (country: String?, city: String?) {
        var code = Places.flag(in: name)
        let text = " " + Places.plain(name) + " "
        if code == nil { code = countryWords.first { text.contains(" \(Places.plain($0.word)) ") }?.code }
        let words = text.split(separator: " ").map(String.init)
        let pairs = zip(words, words.dropFirst()).map { "\($0) \($1)" }
        let triples = zip(pairs, words.dropFirst(2)).map { "\($0) \($1)" }
        let found = (triples + pairs + words).lazy.compactMap { word in
            self.cityWords[word]?.first { code == nil ? $0.r <= 4 : $0.c == code }
        }.first
        if let found { return (found.c, found.n) }
        if code == nil {
            code = name.split { !$0.isLetter }.map(String.init).first {
                $0.count == 2 && $0 == $0.uppercased() && byCode[$0] != nil && !Places.ambiguous.contains($0)
            }
        }
        return (code, nil)
    }

    static func plain(_ text: String) -> String {
        text.lowercased().map { $0.isLetter ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ")
    }

    static func flag(in text: String) -> String? {
        let letters = text.unicodeScalars.filter { (0x1F1E6...0x1F1FF).contains($0.value) }
        guard letters.count >= 2 else { return nil }
        return letters.prefix(2).compactMap { UnicodeScalar($0.value - 0x1F1E6 + 65) }.map { String($0) }.joined()
    }

    static func clean(_ text: String) -> String {
        let kept = text.unicodeScalars.filter { !($0.properties.isEmojiPresentation || $0.value == 0xFE0F || (0x1F1E6...0x1F1FF).contains($0.value)) }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "|-–—:,·")))
    }
}

extension Server {
    var title: String { Places.shared.country(country)?.n ?? label }
    var label: String {
        let text = Places.clean(name)
        return text.isEmpty ? host : text
    }
    var subtitle: String? {
        guard let place = Places.shared.country(country) else { return city }
        let rest = [place.n, place.e].reduce(label) { $0.replacingOccurrences(of: $1, with: "", options: .caseInsensitive) }
        let text = Places.clean(rest)
        return text.isEmpty ? city : text
    }
}
