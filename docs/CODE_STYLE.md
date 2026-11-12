# Aven code style and checks

This guide applies to independently authored Aven code. Follow the existing architecture and the research/provenance policy in [AGENTS.md](../AGENTS.md). Tool configuration is authoritative for mechanical formatting; this guide covers choices tools cannot make.

## Setup and commands

Use the project's Xcode / Swift 6 toolchain, Python 3.10 or newer, and Homebrew:

```sh
make setup-style
make help
```

Setup installs SwiftLint, Ruff, and clang-format without upgrading already installed formulae. Swift's `swift format` command comes with the toolchain. GN formatting uses the matching binary from the pinned engine checkout, populated by the existing `python3 tools/engine.py sync` workflow; Swift/Python/native-only checks do not need that checkout. These are development tools, not app dependencies, build plugins, or release license clearance.

| Command | Behavior |
| --- | --- |
| `make lint` | Read-only SwiftLint and Ruff checks |
| `make format-check` | Read-only Swift, Python, Objective-C/C++, and GN formatting checks |
| `make check-style` | Both checks; nonzero exit if either fails |
| `make lint FILES="Sources/AvenKit/Preferences.swift"` | Check only the selected source |
| `make format FILES="Sources/AvenUI/TabMediaControls.swift"` | Format only the selected source |
| `make fix FILES="tools/style.py"` | Ruff safe fixes, formatting, then lint; remaining findings fail |
| `make test-style` | Test file selection, write guards, and command behavior |

`FILES` accepts files or directories. Quote individual paths containing spaces, or use the runner directly, for example `python3 tools/style.py check "path with spaces/file.swift"`. Direct commands also accept multiple paths. Read-only commands default to all owned sources. Write commands require explicit paths; a future coordinated cleanup can use `python3 tools/style.py format --all` or `python3 tools/style.py fix --all`.

Only `Package.swift`, source under `Sources/`, `Tests/`, `tools/`, `chromium/bridge/`, `chromium/embedder/`, and `chromium/args.gn` are selected. Generated output, engine/dependency checkouts, research, assets, patches, and HTML/media fixtures are outside the automated scope. Unsupported paths fail visibly rather than silently passing. Native semantic checks remain the responsibility of compilation and engine verification; clang-format checks layout only. Fixture behavior remains covered by the existing renderer smoke workflow.

## Working alongside other agents

- Run checks on your task's files, not every changed file in the shared workspace. Other agents' changes and untracked files are not yours to fix.
- Format only files you own for the current task. Review the result and keep unrelated cleanup out of feature changes. Do not run whole-project writes during concurrent feature work.
- Existing code has not been migrated to these rules. Full-project checks may fail until a separate cleanup is agreed. Resolve findings in your scope; report existing findings outside it without editing or hiding them in a baseline.
- No commit hooks, editor format-on-save configuration, or build-time lint gates are installed. Invoke the commands explicitly.
- Fixes still need review. Ruff's unsafe fixes are disabled, and import sorting is checked but requires a manual fix because initialization order can matter. clang-format preserves include order. Swift formatting preserves import order, access levels, explicitly written initializers, and `forEach` calls. SwiftLint has no equivalent safe/unsafe classification, so the combined fix command reports its remaining findings without invoking blanket autocorrection.
- Use a local, rule-specific suppression only for an intentional exception, with a short reason. Do not disable whole files or weaken shared rules to make a task pass.

## Shared conventions

- UTF-8, LF line endings, spaces, and a final newline. `.editorconfig` describes indentation for participating editors. Let the formatter wrap code; long literals and URLs can exceed the target width.
- Prefer clear names, explicit ownership, and a small diff over cleverness or extra layers. Reuse project helpers and platform APIs. Add a dependency only when the task needs it.
- Comments explain intent, constraints, or ownership that code does not show. Document public behavior when it is not obvious; avoid comments that repeat the statement below them.
- Preserve validation, cancellation, error handling, accessibility, and existing persistence compatibility. Do not swallow errors that could hide data loss. Never rename persisted keys or bridge selectors as a style cleanup.
- Test changed behavior at its owning layer, including the relevant failure path. Formatting does not establish correctness; run the existing focused tests for behavior changes.

## Swift and SwiftUI

- Four-space indentation, a 120-column target, and the repository `.swift-format` rules. Use `UpperCamelCase` for types/protocols and `lowerCamelCase` for members and enum cases, with argument labels that read clearly at call sites.
- Prefer `let`; keep access as narrow as the existing API allows. Use `guard`, optionals, and throwing functions for expected failure. Avoid new `try!` and `as!`; an unavoidable forced unwrap needs a locally clear invariant, especially at foreign API boundaries.
- Keep model/persistence behavior in `AvenKit`, UI behavior in `AvenUI`, and engine types behind `AvenBridge`. Preserve actor isolation; UI/AppKit mutations belong on the main actor. Do not introduce detached work or broad unchecked sendability to silence compiler diagnostics.
- In SwiftUI, keep view state close to its owner and reuse existing controls and styles. Extract a view or helper when it clarifies behavior or reuse, not to satisfy arbitrary function/file size limits. Keep meaningful labels, keyboard access, focus, and reduced-motion handling.
- Keep nontrivial control flow readable instead of packing statements behind semicolons. Let the formatter determine wrapping and braces. SwiftLint deliberately checks a small explicit set of correctness rules, with no overlapping layout rules, name-length limits, or file/function complexity quotas.
- Follow the existing test framework and descriptive test naming in each suite. Compiler and focused Swift tests remain necessary; this setup does not run the type-checked SwiftLint analyzer.

## Python tooling

- Four-space indentation, a 120-column target, Ruff formatting, and double-quoted strings. Use `snake_case` for new functions/variables and `UpperCamelCase` for classes; retain existing externally used names and test conventions.
- Target Python 3.10-compatible syntax. Use the standard library and existing helpers first, `pathlib.Path` for paths, context managers for resources, and argument lists with `subprocess.run(..., check=True)` when a failed command must stop the operation. Use `check=False` only when inspecting and propagating its status.
- Ruff checks Pyflakes (`F`), selected pycodestyle errors (`E4`, `E7`, `E9`), import order (`I`), and bug-prone patterns (`B`). It does not impose docstring coverage, type annotations everywhere, or formatter-conflicting line-length rules. Keep standard-library, third-party, and local imports grouped; review reordering manually.
- Keep command-line entry points small. Validate input before filesystem/build mutations; preserve the tools' atomic writes, signing safeguards, and engine-operation locking. Use the existing `unittest` suite for tooling changes.

## Objective-C, Objective-C++, C++, and GN

- Use clang-format's Chromium preset: two-space indentation and an 80-column target. Includes are preserved in place; maintain required dependency order manually. Public bridge selectors and Swift import names are API, not formatting choices.
- Keep Chromium C++ types inside the embedder, with explicit Objective-C nullability and ownership at the bridge. Preserve weak references, callback lifetime guarantees, and thread/sequence rules. Use Chromium/platform types and existing error handling rather than adding adapters for style alone.
- GN uses its own `gn format`; patches should be authored against the pinned official Chromium source and reviewed with the existing engine workflow. Do not run formatters over `.patch` files or generated upstream trees.

## Tool versions and implementation provenance

Established on 2026-11-08 from Aven's `Package.swift`, owned Swift/Python/bridge sources, and the official sources below. This is development-tooling provenance, with no proprietary third-party implementation research involved. The setup uses Homebrew's installed/stable releases rather than adding another version manager; Swift formatting follows the selected Xcode toolchain, and GN follows `chromium/lock.json`. Review changes in formatter output when upgrading tools; do not mix a tool upgrade with mass formatting during feature work.

Verified locally with Swift 6.3.3 / swift-format 6.3.0, SwiftLint 0.65.1, Ruff 0.17.3, and clang-format 23.1.4. Homebrew does not pin these versions; rerunning setup preserves already installed versions.

- [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/): naming and clarity at call sites.
- [Official swift-format documentation](https://github.com/swiftlang/swift-format) and [configuration](https://github.com/swiftlang/swift-format/blob/main/Documentation/Configuration.md): formatter/lint commands and project settings.
- [SwiftLint documentation](https://github.com/realm/SwiftLint) and [rule directory](https://realm.github.io/SwiftLint/rule-directory.html): explicit rule selection, command-line checks, and autocorrection limitations.
- [Ruff configuration](https://docs.astral.sh/ruff/configuration/) and [fix safety](https://docs.astral.sh/ruff/linter/#fix-safety): scoped checks and safe fixes without unsafe rewrites.
- [Clang format options](https://clang.llvm.org/docs/ClangFormatStyleOptions.html) and [Chromium formatting guidance](https://chromium.googlesource.com/chromium/src/+/main/docs/clang_format.md): Chromium layout and include handling.
- [GN format reference](https://gn.googlesource.com/gn/+/main/docs/reference.md#cmd_format): native GN formatting and read-only checks.

Implementation: `Brewfile`, `Makefile`, `tools/style.py`, `tools/tests/test_style.py`, `.editorconfig`, `.swift-format`, `.swiftlint.yml`, `ruff.toml`, and `.clang-format`. This setup does not determine provenance or release permissions for existing code or dependencies.
