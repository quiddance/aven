"""Compose an opt-in attached probe without modifying the historical timing fixture."""

import hashlib
from pathlib import Path

from ink_variant import SOURCE


def generate(out):
    data = Path(__file__).with_name("Capture.cpp").read_bytes()
    if hashlib.sha256(data).hexdigest() != SOURCE:
        raise ValueError("expected the reviewed QUI-595 source")
    text = data.decode()

    def replace(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise ValueError("ambiguous attached fixture seam")
        text = text.replace(old, new)

    replace("struct Probe :", '#include "Attached.h"\n\nstruct Probe :')
    replace("  void Exercise()", "  Popup attached{nullptr};\n  void Exercise()")
    # This executable supports just the environment and two popup journeys.
    start = text.index('  Require(mode == L"--environment"')
    end = text.index("  OwnedFixtureWatchdog", start)
    text = (
        text[:start]
        + """  Require(mode == L"--environment" || mode == L"--popup-main" ||
              mode == L"--popup-candidate" || mode == L"--popup-query-main" ||
              mode == L"--popup-query-candidate", "invalid popup mode");
"""
        + text[end:]
    )
    replace("  std::_Exit(1);", "  OwnedFixtureWatchdog::fail(1);")
    # Destruction runs in reverse order. Keep the window hooks inside the fixture watchdog.
    replace("  OwnedFixtureWatchdog watchdog;", "  OwnedFixtureWatchdog watchdog;\n  HiddenWindows guard;")
    replace('return mode == L"--retained-main" || mode == L"--retained-candidate";', "return true;")
    replace(
        'mode == L"--initial-main" || mode == L"--retained-main"',
        'mode == L"--popup-main" || mode == L"--popup-query-main"',
    )
    replace("      popup.Child(nullptr);", "")
    replace(
        "      const bool retained = Retained();",
        """      const bool retained = Retained();
      const bool immediate = mode.starts_with(L"--popup-query-");
      int commits = 0;""",
    )
    replace("(retained ? 3 : 2)", "(immediate ? 2 : 3)")
    replace("if (retained && pass)", "if (!immediate && pass)")
    replace(
        """        if (Fresh() || (retained && pass == 0))
          panel.Children().Append(surface);""",
        """        if (pass == 0) {
          OpenAttached(attached, bar.get(), surface, panel.XamlRoot());
          compositor = xaml::Hosting::ElementCompositionPreview::GetElementVisual(surface).Compositor();
        }""",
    )
    replace(
        "          states = kJourney[pass];",
        """          static constexpr std::string_view blank[] = {"empty"};
          states = immediate ? (pass ? kJourney[0] : std::span<const std::string_view>(blank))
                             : kJourney[pass].first(1);""",
    )
    replace('empty ? 2 : state == "restore" ? 3 : 1', "empty ? 0 : 1")
    replace(
        "              co_await compositor.RequestCommitAsync();",
        """              co_await compositor.RequestCommitAsync();
              ++commits;""",
    )
    replace(
        """              auto origin =
                  surface.TransformToVisual(panel).TransformPoint({0, 0});""",
        """              CheckAttached(attached, panel.XamlRoot(), surface, editor, theme, commits);
              Require(commits == 2 * (pass + 1), "unexpected compositor commits");
              if (bar)
                Require(surface.Child().as<controls::Grid>().Children().GetAt(1)
                            .as<controls::Border>().Child() == editor, "native editor replaced");""",
    )
    # Popup content is outside the parent panel's visual tree. Check popup offsets instead.
    replace(" && origin.X == 0 &&\n                          origin.Y == 0 &&", " &&")
    replace(
        "    panel.Children().Clear();",
        """    attached.IsOpen(false);
    attached.Child(nullptr);
    attached = nullptr;
    panel.Children().Clear();""",
    )
    path = out / "Attached.cpp"
    with path.open("xb") as output:
        output.write(text.encode())
    return path
