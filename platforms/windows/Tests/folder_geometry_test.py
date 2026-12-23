"""Check the WinUI folder hinge, face projection and reversible disclosure timing."""

import subprocess
import tempfile
import unittest
from pathlib import Path

WINUI = Path(__file__).resolve().parents[1] / "WinUI"


class FolderGeometryTests(unittest.TestCase):
    def test_folder_opening(self):
        source = r"""
#include "FolderGeometry.h"
#include <cassert>
#include <initializer_list>
#include <cmath>
using Face = aven::winui::FolderGeometry;
bool near(double a, double b) { return std::abs(a - b) < 1e-6; }
int main() {
  Face shut{0}, open{1};
  assert(near(shut.rim_left(), Face::left) && near(shut.rim_right(), Face::right));
  assert(shut.radius() == 2.5 && open.radius() == 1.5);
  assert(near(open.rim_top(), 10.32) && near(open.rim_right(), 23.54));
  assert(near(open.scale(), 0.94) && open.lift() == -1.5);
  assert(open.back_opacity() == 0.75 && shut.back_opacity() == 1);
  assert(Face::progress(1, 0, 180) == 0 && Face::progress(0, 1, 180) == 1);
  assert(Face::progress(0, 1, 90) > 0.68 && Face::progress(0, 1, 90) < 0.69);
  double previous = 0;
  for (int ms = 0; ms <= 180; ++ms) {
    double p = Face::progress(0, 1, ms);
    assert(p >= previous && p <= 1);
    previous = p;
    assert(Face::progress(p, 0, 0) == p && Face::progress(p, 1, 0) == p);
    assert(near(Face::progress(1, 0, ms), 1 - p));
    Face f{p};
    for (auto plane : {f.back(), f.mark()}) {
      auto x = [&](double u, double v) { return u * plane.x + v * plane.shear + plane.dx(); };
      assert(near(x(Face::left, Face::bottom), Face::left));
      assert(near(x(Face::right, Face::bottom), f.base_right()));
      assert(near(plane.y * Face::bottom + plane.dy(), Face::bottom));
    }
    auto mark = f.mark();
    assert(near(mark.y * shut.rim_top() + mark.dy(), f.rim_top()));
    assert(near(Face::left * mark.x + shut.rim_top() * mark.shear + mark.dx(), f.rim_left()));
    assert(mark.shear <= 0 && f.back().shear >= 0);
    const auto badge_y = (Face::height / 2 + 2.5) * mark.y + mark.dy();
    assert(badge_y > f.rim_top() && badge_y < Face::bottom);
  }
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            executable = Path(tmp) / "folder"
            subprocess.run(
                [
                    "clang++",
                    "-std=c++20",
                    "-fsanitize=address,undefined",
                    "-I",
                    WINUI,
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
            subprocess.run([executable], check=True)
