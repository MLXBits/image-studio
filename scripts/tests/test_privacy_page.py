"""The published privacy page (site/privacy/) says what PRIVACY.md, its source, says.

App Store Connect and the app's Help menu link the page, so a change to the
policy must reach both files. Compares the visible words only, not markup.
"""
import html
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
PAGE_URL = "https://mlxbits.github.io/image-studio/privacy/"


def markdown_words(text):
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)  # [label](url) -> label
    text = re.sub(r"^#+\s*", "", text, flags=re.M)  # headings
    text = re.sub(r"^\s*-\s+", "", text, flags=re.M)  # bullets
    text = text.replace("**", "")
    return text.split()


def html_words(text):
    match = re.search(r'<article id="policy">(.*?)</article>', text, re.S)
    if match is None:
        raise AssertionError('site/privacy/index.html has no <article id="policy">')
    body = re.sub(r"<!--.*?-->", "", match.group(1), flags=re.S)
    body = re.sub(r"</?(?:p|li|ul|ol|h\d)\b[^>]*>", " ", body)  # block tags separate words
    body = re.sub(r"<[^>]+>", "", body)  # inline tags (strong, a) don't
    return html.unescape(body).split()


class PrivacyPageTests(unittest.TestCase):
    def test_page_matches_privacy_md(self):
        md = markdown_words((ROOT / "PRIVACY.md").read_text(encoding="utf-8"))
        page = html_words((ROOT / "site/privacy/index.html").read_text(encoding="utf-8"))
        self.assertEqual(" ".join(page), " ".join(md))

    def test_app_and_listing_link_the_published_page(self):
        app_links = (ROOT / "Utilities/AppLinks.swift").read_text(encoding="utf-8")
        listing = (ROOT / "docs/appstore/listing.md").read_text(encoding="utf-8")
        self.assertIn(f'privacyPolicy = URL(string: "{PAGE_URL}")', app_links)
        self.assertIn(f"**Privacy policy URL:** {PAGE_URL}", listing)

    def test_word_helpers_drop_markup(self):
        self.assertEqual(markdown_words("## Hi\n- **Bold** [link](http://x)"), ["Hi", "Bold", "link"])
        self.assertEqual(html_words('<article id="policy"><h2>Hi</h2><a href="x">link</a> &amp;</article>'),
                         ["Hi", "link", "&"])


if __name__ == "__main__":
    unittest.main()
