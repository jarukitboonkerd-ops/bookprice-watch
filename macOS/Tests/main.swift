import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

let start = Date(timeIntervalSince1970: 1_000)
let listed = ["B000000001": Book(title: "Book", price: Price(currency: "THB", cents: 550))]
var state = WishlistState(url: "https://www.amazon.com/hz/wishlist/ls/EXAMPLE")
expect(state.apply(listed, at: start).isEmpty, "Baseline must be silent")
let lower = ["B000000001": Book(title: "Book", price: Price(currency: "THB", cents: 400))]
let alerts = state.apply(lower, at: start.addingTimeInterval(60))
expect(alerts.first?.previous.cents == 550 && alerts.first?.lowest.cents == 400, "Drop has correct history")
expect(state.apply(lower, at: start).isEmpty, "Same price must not repeat")
expect(state.apply(["B000000001": Book(title: "Book", price: nil)], at: start).isEmpty, "Missing price is not free")
let free = ["B000000001": Book(title: "Book", price: Price(currency: "THB", cents: 0))]
expect(state.apply(free, at: start).first?.previous.cents == 400, "Last observed price survives missing price")
expect(state.apply(["B000000001": Book(title: "Book", price: Price(currency: "USD", cents: 200))], at: start).isEmpty, "Currency changes are silent")
_ = state.apply([:], at: start)
expect(state.apply(lower, at: start).isEmpty, "Re-added book begins with a silent scan")
let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: temp) }
let storage = StateStore(directory: temp)
try storage.save(state)
let restored = try storage.load()
expect(restored == state, "State survives an application restart")

let markup = """
<input id="viewItemCount" value="3"/>
<a id="itemName_A" title="Test &amp; Learn" href="/dp/B000000001/">Test</a>
<span id="item-byline-A">by Author (Kindle Edition)</span>
<span id="itemPrice_A"><span class="a-offscreen">THB&nbsp;1,234.50</span></span>
<a id="itemName_B" title="Paperback" href="/dp/B000000002/">Paperback</a>
<span id="item-byline-B">by Author (Paperback)</span>
<span id="itemPrice_B"><span class="a-offscreen">$6.00</span></span>
<a id="itemName_C" title="Unavailable" href="/dp/B000000003/">Unavailable</a>
<span id="item-byline-C">by Author (Kindle Edition)</span>
<input name="showMoreUrl" value="/hz/wishlist/slv/items?paginationToken=abc&amp;lid=EXAMPLE">
"""
let page = try AmazonWishlist.parse(markup)
expect(page.books.count == 2 && page.books["B000000001"]?.title == "Test & Learn", "Only Kindle books and decoded titles")
expect(page.books["B000000001"]?.price?.cents == 123450, "Exact THB price")
expect(page.books["B000000003"]?.price == nil, "Unavailable price remains unknown")
expect(page.next?.query == "paginationToken=abc&lid=EXAMPLE", "Continuation is decoded")
expect((try? AmazonWishlist.parse("<html>Sign in</html>")) == nil, "Error page rejected")
expect((try? AmazonWishlist.parse(markup.replacingOccurrences(of: "value=\"3\"", with: "value=\"4\""))) == nil, "Truncated page rejected")
let cleaned = try AmazonWishlist.shareURL(" https://www.amazon.com/hz/wishlist/ls/EXAMPLE?ref_=wl_share ")
expect(cleaned.absoluteString == state.url, "Share URL is canonicalized")
expect((try? AmazonWishlist.shareURL("https://example.org/hz/wishlist/ls/EXAMPLE")) == nil, "Only Amazon.com accepted")

if CommandLine.arguments.count == 3 {
    let first = try AmazonWishlist.parse(String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8))
    let second = try AmazonWishlist.parse(String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8))
    expect(first.next != nil && second.next == nil, "Saved Amazon pages form a complete list")
    expect(first.books.count == 6 && second.books.count == 10, "Saved Amazon pages contain 16 Kindle editions")
    expect((Array(first.books.values) + Array(second.books.values)).filter { $0.price != nil }.count == 14, "Saved Amazon pages contain 14 readable prices")
}
if CommandLine.arguments.count == 2 {
    let url = try AmazonWishlist.shareURL(CommandLine.arguments[1])
    let live = try AmazonWishlist.fetch(url)
    expect(!live.books.isEmpty && live.books.values.contains { $0.price != nil }, "Live scan returns prices")
    print("Live Amazon scan: \(live.pages) pages, \(live.books.count) Kindle editions, \(live.books.values.filter { $0.price != nil }.count) priced")
}
print("Mac tracker checks passed")
