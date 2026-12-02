import Foundation

struct Price: Codable, Equatable {
    let currency: String
    let cents: Int

    var label: String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let amount = formatter.string(from: NSNumber(value: Double(cents) / 100)) ?? String(cents)
        return (currency == "THB" ? "฿" : "$") + amount
    }
}

struct Book {
    let title: String
    let price: Price?
}

struct PriceDrop: Codable, Equatable, Identifiable {
    let asin: String
    let title: String
    let previous: Price
    let current: Price
    let lowest: Price
    let observedAt: Date

    var id: String { "\(asin)-\(observedAt.timeIntervalSince1970)" }
    var url: URL { URL(string: "https://www.amazon.com/dp/\(asin)")! }
}

struct Observation: Codable, Equatable {
    let date: Date
    let cents: Int
}

struct BookHistory: Codable, Equatable {
    var title: String
    var active = false
    var lastCurrency: String?
    var observations: [String: [Observation]] = [:]
}

struct WishlistState: Codable, Equatable {
    let url: String
    var checkedAt: Date?
    var books: [String: BookHistory] = [:]
    var recentDrops: [PriceDrop] = []
    var pricedCount = 0

    var activeCount: Int { books.values.filter(\.active).count }

    mutating func apply(_ snapshot: [String: Book], at date: Date) -> [PriceDrop] {
        for asin in Array(books.keys) where snapshot[asin] == nil { books[asin]?.active = false }
        var drops: [PriceDrop] = []
        for asin in snapshot.keys.sorted() {
            guard let book = snapshot[asin] else { continue }
            let old = books[asin] ?? BookHistory(title: book.title)
            var entry = old
            entry.title = book.title
            entry.active = true
            if !old.active { entry.lastCurrency = nil }
            if let price = book.price {
                var history = entry.observations[price.currency, default: []]
                let previous = history.last?.cents
                if previous != price.cents || !old.active { history.append(Observation(date: date, cents: price.cents)) }
                entry.observations[price.currency] = history
                entry.lastCurrency = price.currency
                if old.active, old.lastCurrency == price.currency, let previous, price.cents < previous {
                    let lowest = history.map(\.cents).min() ?? price.cents
                    drops.append(PriceDrop(asin: asin, title: book.title,
                                           previous: Price(currency: price.currency, cents: previous), current: price,
                                           lowest: Price(currency: price.currency, cents: lowest), observedAt: date))
                }
            }
            books[asin] = entry
        }
        recentDrops = Array((drops + recentDrops).prefix(20))
        pricedCount = snapshot.values.filter { $0.price != nil }.count
        checkedAt = date
        return drops
    }
}

struct StateStore {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("wishlist.json") }

    static var application: StateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return StateStore(directory: base.appendingPathComponent("Kindle Wishlist Tracker", isDirectory: true))
    }

    func load() throws -> WishlistState? {
        do { return try JSONDecoder().decode(WishlistState.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    func save(_ state: WishlistState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
    }
}

enum TrackerError: LocalizedError {
    case invalidLink, pageUnavailable, incomplete, noPrices, download

    var errorDescription: String? {
        switch self {
        case .invalidLink: return "ใช้ลิงก์จาก Amazon.com Wishlist โดยกด Invite → View only → Copy link"
        case .pageUnavailable: return "Amazon ยังไม่ส่งหน้ารายการกลับมา ลองเปิดลิงก์ในหน้าต่างส่วนตัวเพื่อเช็กว่าเปิดอ่านได้ แล้วลองอีกครั้ง"
        case .incomplete: return "Amazon ส่งรายการมาไม่ครบ ลองเช็กอีกครั้งในภายหลัง"
        case .noPrices: return "พบหนังสือ Kindle แต่ Amazon ยังไม่แสดงราคาซื้อ ลองใหม่ภายหลัง"
        case .download: return "ติดต่อ Amazon ไม่สำเร็จ ตรวจอินเทอร์เน็ตแล้วลองอีกครั้ง"
        }
    }
}

enum AmazonWishlist {
    static let root = URL(string: "https://www.amazon.com")!
    static let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    struct Page {
        let books: [String: Book]
        let next: URL?
    }

    static func shareURL(_ input: String) throws -> URL {
        guard let parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", ["www.amazon.com", "amazon.com"].contains(parts.host?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let id = captures(#"^/hz/wishlist/ls/([A-Z0-9]+)/?$"#, parts.path).first?.first
        else { throw TrackerError.invalidLink }
        return root.appendingPathComponent("hz/wishlist/ls/\(id)")
    }

    static func fetch(_ start: URL) throws -> (books: [String: Book], pages: Int) {
        var url: URL? = start
        var seen = Set<URL>()
        var books: [String: Book] = [:]
        while let current = url {
            guard seen.count < 50, seen.insert(current).inserted else { throw TrackerError.incomplete }
            let page = try parse(download(current))
            guard Set(books.keys).isDisjoint(with: page.books.keys) else { throw TrackerError.incomplete }
            books.merge(page.books, uniquingKeysWith: { first, _ in first })
            url = page.next
        }
        if !books.isEmpty && !books.values.contains(where: { $0.price != nil }) { throw TrackerError.noPrices }
        return (books, seen.count)
    }

    private static func download(_ url: URL) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["-L", "--fail", "--silent", "--compressed", "--proto", "=https", "--max-time", "25",
                             "--retry", "1", "--retry-max-time", "30", "-A", agent,
                             "-H", "Accept-Language: en-US,en;q=0.9", url.absoluteString]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw TrackerError.download }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ html: String) throws -> Page {
        let inputs = captures(#"<input\b([^>]+)>"#, html).map { attributes($0[0]) }
        guard let count = inputs.first(where: { $0["id"] == "viewItemCount" })?["value"].flatMap(Int.init) else {
            throw TrackerError.pageUnavailable
        }
        let anchors = captures(#"<a\b([^>]*\bid="itemName_[^>]+)>"#, html).map { attributes($0[0]) }
        guard count == anchors.count else { throw TrackerError.incomplete }
        var books: [String: Book] = [:]
        let formats = dictionary(captures(#"<span\b[^>]*\bid="item-byline-([^"]+)"[^>]*>([^<]*)</span>"#, html))
        let prices = dictionary(captures(#"<span\b[^>]*\bid="itemPrice_([^"]+)"[^>]*>\s*<span\b[^>]*\bclass="a-offscreen"[^>]*>([^<]*)</span>"#, html))
        for anchor in anchors {
            let id = String((anchor["id"] ?? "").dropFirst("itemName_".count))
            guard formats[id]?.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("(Kindle Edition)") == true else { continue }
            guard let title = anchor["title"], !title.isEmpty,
                  let asin = captures(#"/dp/([A-Z0-9]{10})(?:[/?]|$)"#, anchor["href"] ?? "").first?.first
            else { throw TrackerError.incomplete }
            books[asin] = Book(title: title, price: parsePrice(prices[id]))
        }
        var next: URL?
        if let path = inputs.first(where: { $0["name"] == "showMoreUrl" })?["value"], !path.isEmpty {
            guard let url = URL(string: path, relativeTo: root)?.absoluteURL,
                  url.scheme == "https", url.host == "www.amazon.com", url.path == "/hz/wishlist/slv/items",
                  url.user == nil, url.password == nil, url.port == nil else { throw TrackerError.incomplete }
            if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .contains(where: { $0.name == "paginationToken" && $0.value?.isEmpty == false }) == true { next = url }
        }
        return Page(books: books, next: next)
    }

    private static func parsePrice(_ raw: String?) -> Price? {
        guard let raw, let match = captures(#"^(US\$|\$|USD|THB|฿)\s*([0-9,]+)\.([0-9]{2})$"#,
                                             raw.trimmingCharacters(in: .whitespacesAndNewlines)).first,
              let whole = Int(match[1].replacingOccurrences(of: ",", with: "")), whole < Int.max / 100,
              let fraction = Int(match[2]) else { return nil }
        return Price(currency: ["THB", "฿"].contains(match[0]) ? "THB" : "USD", cents: whole * 100 + fraction)
    }

    private static func dictionary(_ pairs: [[String]]) -> [String: String] {
        Dictionary(pairs.map { ($0[0], decode($0[1])) }, uniquingKeysWith: { first, _ in first })
    }

    private static func attributes(_ text: String) -> [String: String] {
        dictionary(captures(#"([\w-]+)\s*=\s*"([^"]*)""#, text))
    }

    private static func captures(_ pattern: String, _ text: String) -> [[String]] {
        let expression = try! NSRegularExpression(pattern: pattern)
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }

    private static func decode(_ text: String) -> String {
        let named = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " "]
        let expression = try! NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#[0-9]+|[a-z]+);"#)
        var decoded = text
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let tokenRange = Range(match.range(at: 1), in: text), let range = Range(match.range, in: decoded) else { continue }
            let token = String(text[tokenRange])
            let number = token.hasPrefix("#x") ? UInt32(token.dropFirst(2), radix: 16) : UInt32(token.dropFirst())
            if let replacement = named[token] ?? number.flatMap(UnicodeScalar.init).map(String.init) {
                decoded.replaceSubrange(range, with: replacement)
            }
        }
        return decoded
    }
}
