"""Exercise the same selector probe and adopted-sheet cascade used by the desktop adapters."""

import os
import unittest
from pathlib import Path

HEADER = Path(__file__).resolve().parents[1] / "chromium/page_screenshot.h"


@unittest.skipUnless(os.getenv("AVEN_CAPTURE_HEADLESS_SHELL"), "Requires a dedicated Chromium headless shell")
class SiteElementTests(unittest.TestCase):
    def test_selection_preview_and_restoration(self):
        from playwright.sync_api import sync_playwright

        shell = Path(os.environ["AVEN_CAPTURE_HEADLESS_SHELL"]).resolve(strict=True)
        self.assertEqual(shell.name, "chrome-headless-shell")
        script = (
            HEADER.read_text().split("inline void ProbeSiteElement(", 1)[1].split('R"JS(', 1)[1].split(')JS"', 1)[0]
        )
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=shell, headless=True)
            try:
                for scale in (1, 1.5, 2):
                    with self.subTest(scale=scale):
                        page = browser.new_page(viewport={"width": 800, "height": 600}, device_scale_factor=scale)
                        page.set_content(
                            """<!doctype html><style>body{margin:0}
                            button{display:block;width:200px;height:60px}</style>
                            <main><button>First</button><button id="local" class="customer"
                            onclick="window.clicked=true">Second</button></main>"""
                        )
                        selector = page.evaluate(script % (0.1, 0.15))
                        self.assertEqual(
                            selector,
                            "body>main:nth-child(1):nth-last-child(1)>button:nth-child(2):nth-last-child(1)",
                        )
                        self.assertIsNone(page.evaluate(script % (0.9, 0.9)))
                        page.evaluate(
                            """selector => {
                                const sheet = new CSSStyleSheet();
                                sheet.replaceSync(selector + ' { display: none !important; } button { invalid }');
                                document.adoptedStyleSheets = [sheet];
                            }""",
                            selector,
                        )
                        self.assertTrue(page.locator("button").first.is_visible())
                        self.assertFalse(page.locator("#local").is_visible())
                        page.evaluate("document.adoptedStyleSheets=[]")
                        self.assertTrue(page.locator("#local").is_visible())
                        page.evaluate("document.querySelector('main').prepend(document.createElement('button'))")
                        self.assertEqual(page.locator(selector).count(), 0)
                        self.assertFalse(page.evaluate("!!window.clicked"))
                        page.close()
            finally:
                browser.close()


if __name__ == "__main__":
    unittest.main()
