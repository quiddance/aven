"""Reproduce QUI-595's mounted-only timing controls in a private scratch directory."""

import argparse
import hashlib
from pathlib import Path

SOURCE = "0a544e657a935623b89f0badffc7a6ebee1c6c08e033d73fcd6ee906b8e432b9"
DELAY = """          co_await winrt::resume_after(std::chrono::milliseconds(100));
          co_await ui;"""
TURN = """          struct Turn {
            winrt::Microsoft::UI::Dispatching::DispatcherQueue queue;
            bool await_ready() const noexcept { return false; }
            void await_suspend(std::coroutine_handle<> next) const {
              Require(queue.TryEnqueue([next] { next.resume(); }),
                      "dispatcher turn failed");
            }
            void await_resume() const noexcept {}
          };
          co_await Turn{panel.DispatcherQueue()};"""
COMMIT = """          co_await compositor.RequestCommitAsync();
          co_await ui;"""


def variant(mode):
    source = Path(__file__).with_name("Capture.cpp").read_bytes()
    if hashlib.sha256(source).hexdigest() != SOURCE:
        raise ValueError("expected the reviewed QUI-595 source")
    text = source.decode()
    wait = {"delay": DELAY, "turn": TURN, "commit": COMMIT}[mode]
    if mode != "delay":
        text = text.replace("#include <chrono>", "#include <chrono>\n#include <coroutine>")
        wait = r"""          using Clock = std::chrono::steady_clock;
          auto start = Clock::now();
WAIT
          auto finish = Clock::now();
          auto micros = [](auto t) {
            return std::chrono::duration_cast<std::chrono::microseconds>(
                       t.time_since_epoch()).count();
          };
          std::fprintf(stderr, "step=MODE dark=%d before_us=%lld after_us=%lld\n",
                       dark, micros(start), micros(finish));""".replace("WAIT", wait).replace("MODE", mode)
    block = """        if (!Fresh() && !Retained()) {
WAIT
          Require(!window.Visible() && editor.Text().empty() &&
                      editor.FocusState() == xaml::FocusState::Unfocused,
                  "pre-query wait changed editor state");
        }
""".replace("WAIT", wait)
    anchor = "        constexpr int kRegularWidths[]"
    return text.replace(anchor, block + anchor).encode()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("delay", "turn", "commit"))
    parser.add_argument("out", type=Path, help="new scratch directory")
    args = parser.parse_args()
    data = variant(args.mode)
    args.out.mkdir(mode=0o700)
    with (args.out / "Capture.cpp").open("xb") as output:
        output.write(data)
    print(hashlib.sha256(data).hexdigest())
