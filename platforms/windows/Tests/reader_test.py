"""Exercise Aven's Reader code on the host with inert Chromium, HWND and DOM peers."""

import subprocess
import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[3]
ARTICLE = (ROOT / "platforms/desktop/chromium/reader_article.h").read_text()


class ReaderTests(unittest.TestCase):
    def test_article_and_document_ownership(self):
        bridge = (ROOT / "platforms/windows/chromium/page_actions_bridge.h").read_text()
        headers = {
            "article.h": "".join(line for line in ARTICLE.splitlines(True) if not line.startswith('#include "')),
            "reader_bridge.h": bridge[
                bridge.index("struct ReaderBlockDisplay") : bridge.index("struct PageActionDisplay")
            ],
        }
        links_settings_test.LinksSettingsTests.compile_run(self, Path(__file__).with_suffix(".cc").read_text(), headers)

    def test_distilled_markup_is_bounded_plain_text(self):
        script = ARTICLE.split('R"JS(', 1)[1].split(')JS"', 1)[0]
        fixture = """
const assert = require('node:assert/strict');
const node = (tagName, textContent, nested = false) => ({tagName, textContent, querySelector: () => nested});
const read = (nodes, source = {}) => {
  const document = {createElement(tag) {
    assert.equal(tag, 'template');
    return {content: {querySelectorAll: () => nodes}};
  }};
  return (() => { const article = {title: 'News', content: '<article/>', ...source};
  ARTICLE
};
assert.deepEqual(read([node('H1','News'), node('P',' '), node('LI','parent',true), node('H2','Title'),
                       node('P','  text  ')]), {title:'News', blocks:[{text:'Title', heading:true},
                                                                    {text:'text', heading:false}]});
assert.equal(read([], {content:'x'.repeat(2000001)}), null);
assert.equal(read([], {textContent:'  words  '}).blocks[0].text, 'words');
assert.equal(read([], {title:'x'.repeat(2000)}).title.length, 512);
assert.equal(read(Array(500).fill(node('P','row'))).blocks.length, 400);
const large = read(Array(41).fill(node('P','x'.repeat(4096)))).blocks;
assert.equal(large.length, 40);
assert.equal(large[0].text.length, 4000);
"""
        subprocess.run(["node", "-"], input=fixture.replace("ARTICLE", script), text=True, check=True)


if __name__ == "__main__":
    unittest.main()
