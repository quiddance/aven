# Security checks in Aven

The [Security workflow](../.github/workflows/security.yml) uses GitHub-hosted runners. Review its status in [Actions](https://github.com/quiddance/aven/actions/workflows/security.yml) and keep sensitive findings in [Security](https://github.com/quiddance/aven/security). Follow the [private reporting policy](../SECURITY.md) for potential vulnerabilities.

| Event | Checks |
| --- | --- |
| Pull request to `main` | Dependency review compares the proposed changes with the base. CodeQL runs unless the [CI planner](../tools/ci_plan.py) identifies a documentation-only diff. |
| Push to `main` | CodeQL refreshes the baseline. |
| Tuesday at 04:23 UTC | CodeQL repeats the main branch analysis even when the code hasn't changed. |

Dependency review fails its check for newly introduced high or critical advisories across runtime, development and unknown scopes. CodeQL uses GitHub's `security-extended` suite. A successful analysis means the job completed. Review alerts separately. These checks are independent of [Aven's required checks](RELEASING.md#required-checks-for-main). No merge rules or automatic approvals are added.

## Coverage

- Actions, C/C++, JavaScript/TypeScript, Python and Rust use CodeQL's `none` build mode. The C/C++ job infers compilation settings from checked-in files. It lacks the full Chromium tree, generated headers and platform build settings. Patches are not applied. Rust analysis can run build scripts and may lack context for external path dependencies.
- Swift follows the [macOS CI build](../.github/workflows/ci.yml) for AvenUI and CustosGuardian. Keep the sibling Custos revision in sync. The build covers the Swift sources compiled for those products. It excludes iOS-only code and optional integrations absent from this configuration.
- Go builds the updater and VPN helper on macOS with OpenConnect. Windows-only code and test fixtures are outside those builds.

These checks do not establish that the browser is safe from remote code execution. Continue the [Chromium update process](CHROMIUM_UPDATES.md) and review platform-specific changes separately.

## Maintaining dependencies

[Dependabot](../.github/dependabot.yml) checks weekly for version updates to Actions, both Go modules, the standalone adblock and sync provider crates, and WinUI NuGet references. Verify native MSBuild support in the first WinUI update log. The replica, modules workspace and Folio toolbar rely on sibling repositories that a standalone Cargo update cannot resolve. Review their lockfiles with those projects. Swift package dependencies are local paths.

Dependabot alerts, security update PRs and secret scanning alerts are separate [repository settings](https://github.com/quiddance/aven/settings/security_analysis). Keep the dependency graph enabled and use the checked-in CodeQL workflow as the only CodeQL setup. Check the graph and Dependabot job logs for missing or unparsed dependencies. Treat an empty inventory as unverified coverage.

Before merging an update, review changed pins and lockfiles, verify the affected builds and add the [required change note](RELEASING.md#contributing) to the PR. Use `all internal` for maintenance with no user-visible change. Keep action references pinned to full commit hashes.

## Configuration sources

Reviewed on 26 December 2026 against Aven `552869fc`, including its package manifests, [VPN workflow](../.github/workflows/vpn.yml) and CI planner. GitHub documents [Dependabot options](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference), [dependency review](https://github.com/actions/dependency-review-action/tree/v5.0.1), [CodeQL build modes](https://docs.github.com/en/code-security/reference/code-scanning/codeql/build-options-for-compiled-languages) and [workflow options](https://docs.github.com/en/code-security/reference/code-scanning/workflow-configuration-options).
