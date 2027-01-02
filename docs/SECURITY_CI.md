# Security checks in Aven

The [Security workflow](../.github/workflows/security.yml) uses GitHub-hosted runners. Review its status in [Actions](https://github.com/quiddance/aven/actions/workflows/security.yml) and keep sensitive findings in [Security](https://github.com/quiddance/aven/security). Follow the [private reporting policy](../SECURITY.md) for potential vulnerabilities.

| Event | Checks |
| --- | --- |
| Pull request to `main` | Dependency review compares the proposed changes with the base. CodeQL and the additional tools run unless the [CI planner](../tools/ci_plan.py) identifies a documentation-only diff. |
| Push to `main` | All analyzers refresh the baseline. A newer push can cancel an older run. |
| Tuesday at 04:23 UTC | All analyzers repeat the main branch analysis even when the code hasn't changed. |

Dependency review fails its check for newly introduced high or critical advisories across runtime, development and unknown scopes. CodeQL uses GitHub's `security-extended` suite. A successful analysis means the job completed. Review alerts separately. These checks are independent of [Aven's required checks](RELEASING.md#required-checks-for-main). No merge rules or automatic approvals are added.

## Coverage

- Actions, C/C++, JavaScript/TypeScript, Python and Rust use CodeQL's `none` build mode. The C/C++ job infers compilation settings from checked-in files. It lacks the full Chromium tree, generated headers and platform build settings. Patches are not applied. Rust analysis can run build scripts and may lack context for external path dependencies.
- Swift follows the [macOS CI build](../.github/workflows/ci.yml) for AvenUI and CustosGuardian. Keep the sibling Custos revision in sync. The build covers the Swift sources compiled for those products. It excludes iOS-only code and optional integrations absent from this configuration.
- Go builds the updater and VPN helper on macOS with OpenConnect. Windows-only code and test fixtures are outside those builds.

These checks do not establish that the browser is safe from remote code execution. Continue the [Chromium update process](CHROMIUM_UPDATES.md) and review platform-specific changes separately.

## Additional tools

The [reusable workflow](../.github/workflows/security-tools.yml) runs five independent jobs. Each writes SARIF to a temporary runner directory. Reports go to GitHub code scanning with a distinct category per tool and input. The jobs redirect tool diagnostics away from public logs and do not publish report artifacts. Follow the private reporting policy when discussing results. Pull requests can still show annotations to people with access.

| Tool | Scope and limits |
| --- | --- |
| [Semgrep Community Edition](https://docs.semgrep.dev/customize-semgrep-ce) | Runs the registry's maintained `p/default` rules locally in a digest-pinned container with a read-only checkout and metrics disabled. Rules can change independently of the image. |
| [OSV-Scanner](https://google.github.io/osv-scanner/usage/scan-source) | Checks tracked `Cargo.lock` and `go.mod` files, including Rust workspaces with external path dependencies. It queries OSV for package metadata. Local path dependencies without a published version and the Chromium pin require separate review. |
| [govulncheck](https://pkg.go.dev/golang.org/x/vuln/cmd/govulncheck) | Checks packages in the updater and VPN modules against the Go vulnerability database on macOS. Uses the VPN Go toolchain for both. Excludes Windows-only code and fixture builds. |
| [PSScriptAnalyzer](https://learn.microsoft.com/en-us/powershell/utility-modules/psscriptanalyzer/overview) | Applies the default rules to Windows scripts under `platforms/windows` using PowerShell on Linux. The [report formatter](../.github/scripts/powershell-report.ps1) preserves file and line references. This does not exercise Windows runtime behavior. |
| [Clang Static Analyzer](https://clang.llvm.org/analyzer/) | Uses the macOS SDK for the Objective-C bridge and Dock plug-in, pairing input C code, OpenConnect provider and the C++ desktop workspace test translation unit with its shared headers. The workflow does not run the test executable. Chromium-dependent Objective-C++ and C++ files need generated headers and the engine build configuration, which these hosted jobs lack. |

Findings are advisory. Tool failures, missing or invalid reports and failed uploads fail their job. When upgrading tools, update the Semgrep image digest, OSV and PowerShell release checksums and Go module version in the workflow. Keep the upload action aligned with the CodeQL workflow. Verify each report category in GitHub after a main branch run.

## Maintaining dependencies

All four ecosystems use a seven-day [Dependabot version update cooldown](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference#cooldown).
This leaves security update PRs eligible immediately. Reviewed 27 December 2026.

[Dependabot](../.github/dependabot.yml) checks weekly for version updates to Actions, both Go modules, the standalone adblock and sync provider crates, and WinUI NuGet references. Verify native MSBuild support in the first WinUI update log. The modules workspace and Folio toolbar rely on sibling repositories that a standalone Cargo update cannot resolve. Review their lockfiles with those projects. Swift package dependencies are local paths.

Dependabot alerts, security update PRs and secret scanning alerts are separate [repository settings](https://github.com/quiddance/aven/settings/security_analysis). Keep the dependency graph enabled and use the checked-in CodeQL workflow as the only CodeQL setup. Check the graph and Dependabot job logs for missing or unparsed dependencies. Treat an empty inventory as unverified coverage.

Before merging an update, review changed pins and lockfiles, verify the affected builds and add the [required change note](RELEASING.md#contributing) to the PR. Use `all internal` for maintenance with no user-visible change. Keep action references pinned to full commit hashes.

## Configuration sources

The additional tools use the manifests, [Swift package](../Package.swift), [pairing build](../modules/kit/build.rs), [Dock build](../tools/engine.py), [portable core](../.github/workflows/portable-core.yml) and VPN workflow at Aven `e2db0381`. Tool references above and [GitHub's SARIF upload guidance](https://docs.github.com/en/code-security/how-tos/find-and-fix-code-vulnerabilities/integrate-with-existing-tools/upload-sarif-file) were reviewed on 26 December 2026.

Reviewed on 26 December 2026 against Aven `552869fc`, including its package manifests, [VPN workflow](../.github/workflows/vpn.yml) and CI planner. GitHub documents [Dependabot options](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference), [dependency review](https://github.com/actions/dependency-review-action/tree/v5.0.1), [CodeQL build modes](https://docs.github.com/en/code-security/reference/code-scanning/codeql/build-options-for-compiled-languages) and [workflow options](https://docs.github.com/en/code-security/reference/code-scanning/workflow-configuration-options).

On 1 January 2027, [Swift CodeQL](https://github.com/quiddance/aven/actions/runs/53193817093/job/164725162433) spent 2,616 seconds building the two products under tracing. QUI-779 keeps the Arm64 release configuration and release assertions for extraction and disables optimization only in the analysis build. Both products still compile from source under the tracer. The independent required build and XCTest run retain release optimization. Sources include Aven at 618b8344, the job log and the Swift compiler's help for optimization and assertion settings.
