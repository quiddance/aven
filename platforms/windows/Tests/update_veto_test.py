"""Exercise Aven's Windows update approval methods with a controlled helper."""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body


def main():
    source = (Path(__file__).resolve().parents[1] / "chromium/browser_updates.h").read_text()
    methods = "\n".join(
        body(source, name) for name in ("bool BeginRestart()", "void CancelRestart()", "void OwnerClosed(")
    )
    harness = r"""
#include <cassert>
#include <string>
struct State {
  bool restarting_ = false, stopping_ = false, check_after_cancel_ = false;
  bool live = true;
  int discarded = 0, notifications = 0;
  std::wstring status_ = L"Ready";
  struct Timer { void Stop() {} } polling_, reading_;
  struct Callback { void Reset() {} } changed_;
  bool Ready() const { return live; }
  void Schedule() {}
  void Notify() { ++notifications; }
  void Cancel() { ++discarded; live = false; }
  METHODS
};
int main() {
  State s;
  assert(s.BeginRestart() && !s.BeginRestart());
  s.CancelRestart();
  s.CancelRestart();  // Multiple owners can report the same veto.
  assert(s.Ready() && !s.restarting_ && !s.discarded);
  assert(s.status_ == L"Ready" && s.notifications == 2);
  assert(s.BeginRestart());
  s.live = false;
  s.CancelRestart();
  assert(s.discarded == 1 && !s.BeginRestart());
  assert(s.status_.find(L"Check for updates") != std::wstring::npos);
  State close;
  assert(close.BeginRestart());
  close.CancelRestart();
  close.OwnerClosed(false);
  assert(close.stopping_ && close.discarded == 1 && !close.Ready());
}
""".replace("METHODS", methods)
    with tempfile.TemporaryDirectory(prefix="aven-update-veto-") as directory:
        binary = Path(directory) / "test"
        subprocess.run(
            ["clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror", "-x", "c++", "-", "-o", str(binary)],
            input=harness,
            text=True,
            check=True,
        )
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
