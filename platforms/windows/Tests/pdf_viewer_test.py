"""Exercise the shared PDF response rules and native action gates with synthetic peers."""

import unittest
from pathlib import Path

import links_settings_test
from glance_links_test import method

WINDOWS = Path(__file__).resolve().parents[1]


class PdfViewerTests(unittest.TestCase):
    def test_stream_selection_and_controls(self):
        native = (WINDOWS / "chromium/pdf_native.h").read_text()
        toolbar = (WINDOWS / "WinUI/PdfToolbar.h").read_text()
        patch = (WINDOWS.parent / "desktop/chromium/pdf_viewer.patch").read_text()
        response = patch[patch.index("+  const auto& type =") : patch.index("--- a/chrome/common/")]
        headers = {
            "pdf_response.inc": "\n".join(line[1:] for line in response.splitlines() if line.startswith("+")),
            "pdf_number.inc": method(toolbar, "inline int PdfPageNumber("),
            "pdf_controller.inc": method(native, "windows::PdfDocument* SelectedPdf()")
            + "\n"
            + method(native, "void RunPdf("),
        }
        links_settings_test.LinksSettingsTests.compile_run(self, Path(__file__).with_suffix(".cc").read_text(), headers)


if __name__ == "__main__":
    unittest.main()
