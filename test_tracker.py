import unittest

from tracker import Book, compare_prices, parse_wishlist


class WishlistTests(unittest.TestCase):
    def test_uses_only_kindle_purchase_prices(self):
        page = '''<ul id="g-items">
        <input id="viewItemCount" value="4">
        <a id="itemName_A" href="/dp/B000000001/" title="Kindle book"></a>
        <span id="item-byline-A">by Author (Kindle Edition)</span>
        <span id="itemPrice_A"><span class="a-offscreen">THB&nbsp;1,234.50</span></span>
        <a id="itemName_B" href="/dp/B000000002/" title="Print book"></a>
        <span id="item-byline-B">by Author (Hardcover)</span>
        <span id="itemPrice_B"><span class="a-offscreen">$1.00</span></span>
        <a id="itemName_C" href="/dp/B000000003/" title="Price missing"></a>
        <span id="item-byline-C">by Author (Kindle Edition)</span>
        <span class="a-offscreen">$0.00</span>
        <a id="itemName_D" href="/dp/B000000004/" title="Free Kindle book"></a>
        <span id="item-byline-D">by Author (Kindle Edition)</span>
        <span id="itemPrice_D"><span class="a-offscreen">$0.00</span></span>
        <input name="showMoreUrl" value="/hz/wishlist/slv/items?paginationToken=abc&amp;lid=ABC">
        </ul>'''
        books, next_url = parse_wishlist(page)
        self.assertEqual(books, {
            'B000000001': Book('Kindle book', 'THB', 123450),
            'B000000003': Book('Price missing', None, None),
            'B000000004': Book('Free Kindle book', 'USD', 0),
        })
        self.assertTrue(next_url.endswith('paginationToken=abc&lid=ABC'))

    def test_rejects_challenge_or_incomplete_markup(self):
        with self.assertRaises(ValueError):
            parse_wishlist('<html>Sign in</html>')
        with self.assertRaises(ValueError):
            parse_wishlist('<input id="viewItemCount" value="1">')

    def test_blank_pagination_token_ends_the_list(self):
        _, next_url = parse_wishlist('''<input id="viewItemCount" value="0">
        <input name="showMoreUrl" value="/hz/wishlist/slv/items?paginationToken=&amp;lid=ABC">''')
        self.assertIsNone(next_url)

    def test_rejects_pagination_on_a_different_host(self):
        with self.assertRaises(ValueError):
            parse_wishlist('''<input id="viewItemCount" value="0">
            <input name="showMoreUrl" value="https://example.org/hz/wishlist/slv/items?paginationToken=abc">''')


class PriceTests(unittest.TestCase):
    def test_notifies_only_once_per_drop_and_retains_low(self):
        state, alerts = compare_prices({}, {'A': Book('Book', 'THB', 500)}, 'first')
        self.assertEqual(alerts, [])
        state, alerts = compare_prices(state, {'A': Book('Book', 'THB', 400)}, 'drop')
        self.assertEqual([(a['previous'], a['current'], a['lowest']) for a in alerts], [(500, 400, 400)])
        state, alerts = compare_prices(state, {'A': Book('Book', 'THB', 400)}, 'same')
        self.assertEqual(alerts, [])
        state, alerts = compare_prices(state, {'A': Book('Book', 'THB', 550)}, 'rise')
        self.assertEqual(alerts, [])
        _, alerts = compare_prices(state, {'A': Book('Book', 'THB', 450)}, 'second drop')
        self.assertEqual(alerts[0]['lowest'], 400)

    def test_keeps_last_observation_when_price_is_unavailable(self):
        state, _ = compare_prices({}, {'A': Book('Book', 'USD', 500)}, 'first')
        state, _ = compare_prices(state, {'A': Book('Book', None, None)}, 'missing')
        _, alerts = compare_prices(state, {'A': Book('Book', 'USD', 0)}, 'free')
        self.assertEqual(alerts[0]['previous'], 500)
        self.assertEqual(alerts[0]['lowest'], 0)

    def test_currency_change_and_readded_title_start_without_alert(self):
        state, _ = compare_prices({}, {'A': Book('Book', 'THB', 500)}, 'first')
        _, alerts = compare_prices(state, {'A': Book('Book', 'USD', 100)}, 'other currency')
        self.assertEqual(alerts, [])
        state, _ = compare_prices(state, {}, 'removed')
        _, alerts = compare_prices(state, {'A': Book('Book', 'THB', 400)}, 'readded')
        self.assertEqual(alerts, [])
