"""Record Kindle purchase price changes from an Amazon.com shareable Wishlist."""
import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
from decimal import Decimal
import fcntl
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import subprocess
import tempfile
from typing import Optional
from urllib.parse import parse_qs, urljoin, urlsplit


AMAZON = 'https://www.amazon.com'
USER_AGENT = (
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
)


@dataclass(frozen=True)
class Book:
    title: str
    currency: Optional[str]
    cents: Optional[int]


class WishlistPage(HTMLParser):
    def __init__(self):
        super().__init__()
        self.items = {}
        self.count = None
        self.more = None
        self.capture = None
        self.price_id = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        element_id = attrs.get('id', '')
        if tag == 'input' and element_id == 'viewItemCount':
            self.count = int(attrs['value'])
        if tag == 'input' and attrs.get('name') == 'showMoreUrl':
            self.more = attrs.get('value')
        if tag == 'a' and element_id.startswith('itemName_'):
            item_id = element_id.removeprefix('itemName_')
            self.items.setdefault(item_id, {}).update(
                href=attrs.get('href', ''), title=attrs.get('title', ''),
            )
        if tag == 'span' and element_id.startswith('item-byline-'):
            self.capture = (element_id.removeprefix('item-byline-'), 'format')
        if tag == 'span' and element_id.startswith('itemPrice_'):
            self.price_id = element_id.removeprefix('itemPrice_')
        if tag == 'span' and self.price_id and 'a-offscreen' in attrs.get('class', '').split():
            self.capture = (self.price_id, 'price')
            self.price_id = None

    def handle_endtag(self, tag):
        if tag == 'span':
            self.capture = None
            self.price_id = None

    def handle_data(self, data):
        if self.capture:
            item_id, field = self.capture
            item = self.items.setdefault(item_id, {})
            item[field] = item.get(field, '') + data


def parse_wishlist(document):
    page = WishlistPage()
    page.feed(document)
    page.close()
    if page.count is None or page.count != len(page.items):
        raise ValueError('Amazon did not return a complete Wishlist page')
    books = {}
    for item in page.items.values():
        if not item.get('format', '').strip().endswith('(Kindle Edition)'):
            continue
        asin = re.search(r'/dp/([A-Z0-9]{10})(?:[/?]|$)', item['href'])
        if not asin or not item['title']:
            raise ValueError('A Kindle Wishlist item is missing its product URL or title')
        price = re.fullmatch(r'(US\$|\$|USD|THB|฿)\s*([\d,]+\.\d{2})', item.get('price', '').strip())
        if price:
            currency = 'THB' if price[1] in ('THB', '฿') else 'USD'
            books[asin[1]] = Book(item['title'], currency, int(Decimal(price[2].replace(',', '')) * 100))
        else:
            books[asin[1]] = Book(item['title'], None, None)

    next_url = None
    if page.more:
        candidate = urljoin(AMAZON, page.more)
        url = urlsplit(candidate)
        if url.scheme != 'https' or url.netloc != 'www.amazon.com' or url.path != '/hz/wishlist/slv/items':
            raise ValueError('Unexpected Amazon Wishlist pagination URL')
        if parse_qs(url.query).get('paginationToken'):
            next_url = candidate
    return books, next_url


def fetch_books(url):
    seen = set()
    books = {}
    while url:
        if url in seen or len(seen) >= 50:
            raise ValueError('Amazon Wishlist pagination did not finish')
        seen.add(url)
        result = subprocess.run([
            '/usr/bin/curl', '-L', '--fail', '--silent', '--show-error', '--compressed',
            '--max-time', '25', '--retry', '1', '--retry-max-time', '30',
            '-A', USER_AGENT, '-H', 'Accept-Language: en-US,en;q=0.9', url,
        ], capture_output=True, check=True, text=True, encoding='utf-8', errors='replace')
        page, url = parse_wishlist(result.stdout)
        books.update(page)
    return books, len(seen)


def read_pages(paths):
    books = {}
    for index, path in enumerate(paths):
        page, next_url = parse_wishlist(path.read_text(encoding='utf-8', errors='replace'))
        if bool(next_url) != (index + 1 < len(paths)):
            raise ValueError('The local files do not contain the full Wishlist')
        if books.keys() & page.keys():
            raise ValueError('The local files contain a repeated Kindle listing')
        books.update(page)
    return books, len(paths)


def compare_prices(state, books, observed_at):
    updated = {asin: {**entry, 'active': asin in books} for asin, entry in state.items()}
    alerts = []
    for asin, book in books.items():
        old = state.get(asin, {})
        entry = {**old, 'title': book.title, 'active': True}
        updated[asin] = entry
        if book.cents is None:
            if not old.get('active'):
                entry.pop('currency', None)
            continue
        histories = dict(old.get('histories', {}))
        history = list(histories.get(book.currency, []))
        previous = history[-1]['cents'] if history else None
        if previous != book.cents or not old.get('active'):
            history.append({'at': observed_at, 'cents': book.cents})
        histories[book.currency] = history
        entry.update(currency=book.currency, histories=histories)
        if (old.get('active') and old.get('currency') == book.currency
                and previous is not None and book.cents < previous):
            alerts.append({
                'title': book.title, 'url': f'{AMAZON}/dp/{asin}', 'currency': book.currency,
                'previous': previous, 'current': book.cents,
                'lowest': min(observation['cents'] for observation in history),
            })
    return updated, alerts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('wishlist', nargs='?')
    parser.add_argument('--state', type=Path)
    parser.add_argument('--page', action='append', type=Path, help='Read a downloaded page in order')
    parser.add_argument('--next-url', type=Path, help='Print the next URL from a downloaded page')
    args = parser.parse_args()
    if args.next_url:
        _, next_url = parse_wishlist(args.next_url.read_text(encoding='utf-8', errors='replace'))
        if next_url:
            print(next_url)
        return
    if not args.wishlist or not args.state:
        parser.error('Provide the Wishlist URL and --state')
    url = urlsplit(args.wishlist)
    if url.scheme != 'https' or url.netloc != 'www.amazon.com' or not re.fullmatch(r'/hz/wishlist/ls/[A-Z0-9]+/?', url.path):
        parser.error('Provide an Amazon.com Wishlist share URL')
    wishlist = AMAZON + url.path.rstrip('/')
    path = args.state.resolve()
    with path.with_suffix(path.suffix + '.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = json.loads(path.read_text()) if path.exists() else {'wishlist': wishlist, 'books': {}}
        if state['wishlist'] != wishlist:
            raise ValueError('The state file belongs to a different Wishlist')
        books, page_count = read_pages(args.page) if args.page else fetch_books(wishlist)
        if books and not any(book.cents is not None for book in books.values()):
            raise ValueError('Amazon returned Kindle listings without any readable purchase prices')
        timestamp = datetime.now(timezone.utc).isoformat(timespec='seconds')
        observations, alerts = compare_prices(state['books'], books, timestamp)
        with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=path.parent, delete=False) as output:
            json.dump({'wishlist': wishlist, 'books': observations}, output, ensure_ascii=False, indent=2)
            output.write('\n')
            temporary_path = Path(output.name)
        temporary_path.replace(path)
    print(json.dumps({
        'checked_at': timestamp, 'pages': page_count, 'kindle_editions': len(books),
        'prices_found': sum(book.cents is not None for book in books.values()),
        'currencies': sorted({book.currency for book in books.values() if book.currency}),
        'unpriced': [book.title for book in books.values() if book.cents is None], 'alerts': alerts,
    }, ensure_ascii=False))


if __name__ == '__main__':
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(error.stderr.strip() or 'Amazon request failed')
    except (OSError, ValueError) as error:
        raise SystemExit(str(error))
