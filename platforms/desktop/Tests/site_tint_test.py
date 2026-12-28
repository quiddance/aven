"""Exercise Aven's native palette mapping without launching an app or using a profile."""

import subprocess
import tempfile
import unittest
from pathlib import Path

CHROMIUM = Path(__file__).resolve().parents[1] / "chromium"


def tint_function():
    patch = (CHROMIUM / "site_tint.patch").read_text()
    additions = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
    start = additions.index("SkColor4f AvenTintColor(")
    return additions[start : additions.index("\n}", start) + 2]


def build(executable, program):
    source = (
        """
        #include <algorithm>
        #include <cassert>
        #include <iostream>
        #include "site_tint.h"
        struct SkColor4f { float fR, fG, fB, fA; };
        """
        + tint_function()
        + program
    )
    subprocess.run(
        [
            "clang++",
            "-std=c++20",
            "-Werror=unsafe-buffer-usage",
            "-I",
            CHROMIUM,
            "-x",
            "c++",
            "-",
            "-o",
            executable,
        ],
        input=source,
        text=True,
        check=True,
    )


class SiteTintTests(unittest.TestCase):
    def test_frame_scope_and_accessibility(self):
        # Exercise the patch around the actual paint call with nested frame peers.
        patch = (CHROMIUM / "site_tint.patch").read_text()
        start = patch.index("+  const uint32_t previous_tint")
        end = patch.index("\n", patch.index("+  context.SetAvenSiteTint(previous_tint);", start))
        paint = "\n".join(line[1:] for line in patch[start:end].splitlines())
        with tempfile.TemporaryDirectory() as temporary:
            executable = Path(temporary) / "frame"
            build(
                executable,
                """
                struct Context {
                  uint32_t tint;
                  uint32_t AvenSiteTint() const { return tint; }
                  void SetAvenSiteTint(uint32_t value) { tint = value; }
                };
                struct Document {
                  uint32_t tint;
                  bool print = false, forced = false;
                  uint32_t AvenSiteTint() const { return tint; }
                  bool Printing() const { return print; }
                  bool InForcedColorsMode() const { return forced; }
                };
                struct Layer {
                  void Paint(Context& context, uint32_t expected);
                };
                void PaintFrame(Context& context, Document* document, uint32_t paint_flags) {
                  Layer layer_painter;
                """
                + paint
                + """
                }
                void Layer::Paint(Context& context, uint32_t expected) {
                  assert(context.tint == expected);
                  if (expected) {
                    Document child{0};
                    PaintFrame(context, &child, 0);
                    assert(context.tint == expected);
                  }
                }
                int main() {
                  Context context{0};
                  Document page{0xff102030};
                  PaintFrame(context, &page, page.tint);
                  assert(!context.tint);
                  page.print = true;
                  PaintFrame(context, &page, 0);
                  page.print = false;
                  page.forced = true;
                  PaintFrame(context, &page, 0);
                  page.forced = false;
                  PaintFrame(context, &page, page.tint);
                  assert(!context.tint);
                }
                """,
            )
            subprocess.run([executable], check=True)

    def test_native_tint(self):
        with tempfile.TemporaryDirectory() as temporary:
            executable = Path(temporary) / "tint"
            build(
                executable,
                """
                int main() {
                  std::string_view css = "/*aven-tint:FF0066FF*/p{}";
                  const auto tint = aven::TakeSiteTint(css);
                  assert(tint == 0xff0066ff && css == "p{}");
                  for (std::string_view invalid : {"", "/*aven-tint:123*/",
                           "/*aven-tint:1234567X*/", "/*aven-tint:FF1234567*/",
                           "a{}/*aven-tint:FF123456*/"}) {
                    auto copy = invalid;
                    assert(!aven::TakeSiteTint(copy) && copy == invalid);
                  }

                  SkColor4f source{.15f, .4f, .9f, .6f};
                  const auto off = AvenTintColor(source, 0);
                  assert(off.fR == source.fR && off.fG == source.fG &&
                         off.fB == source.fB && off.fA == source.fA);
                  source.fA = 0;
                  const auto clear = AvenTintColor(source, tint);
                  assert(clear.fA == 0 && clear.fR == source.fR);
                  for (uint32_t hue : {0xff0000, 0x00ff00, 0x0000ff, 0xff8800}) {
                    for (uint32_t amount : {1, 127, 255}) {
                      SkColor4f last{-1, -1, -1, -1};
                      for (int i = 0; i <= 255; ++i) {
                        float v = i / 255.f;
                        auto next = AvenTintColor({v,v,v,.6f}, (amount << 24) | hue);
                        assert(next.fR > last.fR && next.fG > last.fG && next.fB > last.fB);
                        assert(next.fR <= 1 && next.fG <= 1 && next.fB <= 1 && next.fA == .6f);
                        last = next;
                      }
                    }
                  }
                  const auto dark = AvenTintColor({0,0,0,1}, tint);
                  const auto light = AvenTintColor({1,1,1,1}, tint);
                  assert(dark.fR > dark.fB && light.fB > light.fR);
                }
                """,
            )
            subprocess.run([executable], check=True)


if __name__ == "__main__":
    unittest.main()
