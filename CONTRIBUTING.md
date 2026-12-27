# Contributing to Aven

You can help without building Chromium. A correction to the [user-facing behavior docs](docs/UI_BEHAVIOR.md), a reproducible bug report or a small regression test makes a useful first contribution.

Read the [code of conduct](CODE_OF_CONDUCT.md). If an issue could put someone’s browser or data at risk, [report it privately](SECURITY.md) before posting code or reproduction steps.

## Start with one change

Search [existing issues](https://github.com/quiddance/aven/issues) first. For a bug, [include the steps](https://github.com/quiddance/aven/issues/new?template=bug_report.yml), your platform and version, and the expected and actual results. Redact private tabs, account details and tokens. For a larger feature, check the [roadmap](ROADMAP.md) and discuss the user need on [Discord](https://aven.space/discord) or in an issue before committing to a design.

For external contributions, fork the repository. Start each task from the latest `main` and open one PR for all affected clients. If you have Linear access, find or create the primary ticket first. Follow the [branch](docs/PLATFORM_DEVELOPMENT.md#start-a-task) and [PR title](docs/PLATFORM_DEVELOPMENT.md#link-the-pull-request) rules. If you have neither Linear access nor a ticket ID, omit the ID and link any relevant GitHub issue.

For [bug fixes](docs/PLATFORM_DEVELOPMENT.md#bug-fix-parity), check every client and fix all matching implementations together. For [new macOS features](docs/PLATFORM_DEVELOPMENT.md#macos-feature-parity), track each other client's work separately. If you can't update Linear, list the affected clients and outstanding updates in the PR.

## Documentation-only changes

Edit the file directly on GitHub or in your fork. Preview the rendered Markdown, follow the links you changed and check that examples match the current behavior. Tell reviewers what you checked. **You can skip the build and release note.**

This applies to root Markdown files, Markdown in `docs/`, `plans/` and `advisor-plans/`, guide images in `docs/` and `assets/readme/`, the pull request template and READMEs under `platforms/`, `core/`, `tools/` and `assets/`. CI checks the paths on both sides of a rename. Release notes, files in `changes/`, packaged notices, workflow configuration and mixed code changes follow the regular process.

## Code changes

1. Find the relevant component in the [architecture guide](docs/ARCHITECTURE.md). Follow the [build instructions](README.md#build-from-source) for your target. Use a separate test build and disposable profiles. Keep your everyday browser and workspace out of testing.
2. Follow the [research policy](AGENTS.md). Describe what a user can observe, record sources and dates, and implement independently. Keep proprietary implementation details, copied assets and private data out of the repository and PR. Review [source and license requirements](docs/PROVENANCE.md) before adding dependencies or artwork.
3. For interface changes, read [DESIGN.md](DESIGN.md) and [UI behavior](docs/UI_BEHAVIOR.md) first. Update the behavior guide in the same PR, including keyboard access, focus, accessibility, failure states and platform differences.
4. Add a test at the layer that owns the behavior. Cover the failure case too. Run the relevant tests and [style checks](docs/CODE_STYLE.md) on the files you touched. For example, a change to the CI planner can be checked without a browser build.

   ```sh
   make setup-style
   make lint FILES="tools/ci_plan.py tools/tests/test_ci_plan.py"
   make format-check FILES="tools/ci_plan.py tools/tests/test_ci_plan.py"
   python3 -m unittest discover -s tools/tests -p 'test_ci_plan.py'
   ```

   For macOS, run window and focus tests in an [isolated test session](docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop).

5. Add a new two-line [release fragment](docs/RELEASING.md#contributing) under `changes/`. For example, `changes/sidebar-focus.md` might contain

   ```text
   macos fix
   Closing a background tab keeps keyboard focus on the current page.
   ```

   Use `internal` for engineering work with no user-visible change. Leave published fragments intact.

## Open a pull request

Target `main`. Explain the problem and the change, link any related issue and list the checks you ran. Call out platforms or cases you couldn’t verify. Include sanitized screenshots when they help explain a visible change.

Submit contributions to Aven-owned source under the [Apache License, Version 2.0](LICENSE). Only submit material you have authority to license. Keep upstream terms and attribution intact. See [license and source materials](README.md#license-and-source-materials) for third-party code, names and artwork.
