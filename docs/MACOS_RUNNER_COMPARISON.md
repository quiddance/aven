# macOS runner decision

**Keep GitHub-hosted PR checks. Check available Mac concurrency first.** The queue was often long enough to delay a merge. Moving only the client build would leave other jobs waiting for the same pool. A small paired trial could test whether a second pool helps during bursts. No Depot trial, access change or migration has been approved or performed as part of this study.

## What blocked the result

The 28 December 2026 snapshot of [main's rules](https://github.com/quiddance/aven/rules) required **macOS build and tests**, **Aven required checks** and **preview**. The [aggregate check](../.github/workflows/ci.yml) waits for every selected component. The [release preview](../.github/workflows/release-check.yml) runs independently. The separate [Swift CodeQL build](../.github/workflows/security.yml) also consumes a Mac slot.

| Successful first attempts with the Mac job | PRs | Main pushes |
| --- | ---: | ---: |
| Observations | 23 | 8 |
| Median Mac wait | 15m 13s | 29.5s |
| 90th percentile Mac wait | 68m 13s | 10m 40s |
| Median Mac runtime | 19m 47s | 19m 44s |
| Median time to required results | 35m 24s | 21m 30.5s |
| Mac wait of at least five minutes | 16 | 1 |

The Mac job finished last among the component checks on 21 of 23 PR runs. Removing only its wait in a replay would have saved a median **8m 55s** at the required result. That estimate holds every other job and the final gate overhead fixed. It does not predict Depot performance.

- [A 115m 15s wait](https://github.com/quiddance/aven/actions/runs/52159971895/job/161290603090) accounted for the full 115m 15s in this model.
- [A 24m 04s wait](https://github.com/quiddance/aven/actions/runs/52200982259) had no effect on the required finish in the replay because tooling finished later.
- Swift CodeQL finished after the required result on 16 of the 21 PR runs with matching completed first-attempt Security results. The median time to the last job across the three workflows was 66m 48s for those 21. Two Security runs were still pending. Keep the instrumented build and track both finish times.

The sample spans a [Swift build change](https://github.com/quiddance/aven/pull/229). Two successful PR jobs using the new build started waiting 15 seconds apart and waited [3 seconds](https://github.com/quiddance/aven/actions/runs/52286527213/job/161699395897) and [6m 38s](https://github.com/quiddance/aven/actions/runs/52286573114/job/161699529683). A [cancelled job](https://github.com/quiddance/aven/actions/runs/52286560658) waited 16m 25s. Bursts persisted. The new-build sample is too small to estimate a steady rate.

## Capacity and cost

[GitHub's published Team limits](https://docs.github.com/en/actions/reference/limits) are 60 standard jobs overall and five Mac jobs shared across standard and larger runners. Check the actual organization allowance and any support increases before spending. The workflow concurrency groups cancel superseded runs per PR or ref. They do not reserve a Mac for a PR.

The observed peak in this repository was five concurrent Mac jobs. Five were active during 34,631 of 37,046 aggregate seconds of PR client queue time (93.5%). Swift CodeQL used 58% of observed Mac execution seconds across workflows. The client job used 22%. The overlap is consistent with contention. It cannot distinguish other repositories, provider capacity or an account-specific limit. Ask GitHub about an increase before routing jobs elsewhere. Preserve analysis and main verification coverage.

| Runner | Public specification | Marginal compute basis |
| --- | --- | --- |
| [GitHub macos-26](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) | Arm64, 3 CPUs, 7 GB | [Free standard compute for public repositories](https://docs.github.com/en/actions/concepts/billing-and-usage) |
| [Depot depot-macos-26](https://depot.dev/docs/github-actions/runner-types) | M4, 8 CPUs, 20 GB | $0.08 per elapsed minute at listed rates, subject to plan terms |

Depot also warns that its Mac pool can queue. The larger machine changes compute time as well as capacity. The same OS label does not establish toolchain equality.

## Proposed trial, disabled by default

1. **Obtain explicit approval before enabling access or spending.** Confirm runner availability, repository allowlist, effective pricing, independent budget enforcement and release headroom. [Depot setup](https://depot.dev/docs/github-actions/quickstart) can require public runner access. Use a dedicated public test repository with only manually dispatched, reviewed workflow code. Verify that the GitHub control shares Aven's standard public Mac runner class and concurrency pool. Restrict the trial-only Depot group to the test repository and approved workflow. Never widen an existing release runner group to public jobs. Stop if the control is unmatched or the harness cannot exclude untrusted workflows and isolate cache and budget.
2. **Cap exposure.** Run one quiet pair followed by at most two burst pairs, one pair at a time. Require a hard incremental limit of $12, no plan change and no use of reserved release capacity or credits. Three Depot jobs at a 45-minute execution timeout cost up to $10.80 at list rate before any overhead. Charge failed and cancelled work to the same limit. Recheck the remaining balance before each pair. Do not retry automatically. Abort for release contention, unexpected cost or access, or if a pair is still pending after 60 minutes including queueing.
3. **Fix the inputs.** Use the public [Aven revision](https://github.com/quiddance/aven/commit/7204fcb1f722e9ffb694e09bb03d339fd9361de1) with the same tree as PR 229 and its [Custos pin](https://github.com/quiddance/custos/commit/b0ffc57d7b1a659e912b1fc13515b89aa83adf62). Verify both full SHAs. Use read-only checkout without persisted credentials, no secrets, signing, publishing, private siblings, Chromium compilation or artifact upload. Use empty scratch and dependency directories with no cache actions, automatic restoration or shared writes on either side. Verify [provider cache isolation](https://depot.dev/docs/github-actions/overview) before launch.
4. **Match the environment.** Start both arms from one dispatch without a dependency between them. Select explicit Xcode paths. Compare Arm64, OS and SDK build numbers, Xcode build, Swift, Rust, Cargo and Python versions before accepting results. Retain only the public identities. Reject a mismatch. Follow the pinned workflow's environment, WebAuthn check, locked Custos build and [Swift driver](../tools/ci_swift.py). Require both release products, the full unfiltered suite, identical test inventories, skips and outcomes. A failure or missing result stops the trial for review.
5. **Measure the whole wait.** Use naturally occurring load. Tag a quiet pair when GitHub wait is below one minute and a burst when it reaches five minutes. Record intermediate waits without reclassifying them or buying replacement runs. For each arm report queue, checkout, compilation, tests, execution, failure or cancellation, runner minutes and verified charge. Record any added wait for ordinary PRs. Avoid load generation.
6. **Compare results.** Replay each arm on the same PR 229 timeline below. Report modeled time to all required results and to the last result including Security alongside the original measured times. Shadow jobs cannot establish actual branch-protection latency. A useful signal would be at least five minutes saved at the required result in both bursts, no quiet regression over one minute, equal coverage and acceptable cost per minute saved. Treat fewer observations as inconclusive. Any migration requires a separate decision.

For [PR 229](https://github.com/quiddance/aven/actions/runs/52273340659), express each arm's queue plus job runtime as `T` seconds. The Mac job became ready at 39 seconds, the last other component finished at 855 seconds and the gate took another 6 seconds. The [preview](https://github.com/quiddance/aven/actions/runs/52273340634) finished at 128 seconds and [Security](https://github.com/quiddance/aven/actions/runs/52273340611) at 2,805 seconds. Compute `required = max(128, max(855, 39 + T) + 6)` and `last = max(required, 2805)`. The original 211-second wait and 1,102-second runtime reproduce 22m 38s required and 46m 45s overall. The control used a warm public module cache. Compare the two new cold arms to each other.

On any stop condition, cancel only the trial jobs. After either completion or cancellation, disable dispatch, remove trial-only access and verify the next ordinary checks still use GitHub. Reconcile usage including cancellations. Leave production workflows, branch rules, analysis, caches and release operations untouched.

## Measurement notes

QUI-393 used public [workflow runs](https://docs.github.com/en/rest/actions/workflow-runs) created from 27 December 2026 at 12:00 UTC up to 28 December at 12:00 UTC, with a two-hour lead-in for overlapping jobs. Outcomes were sampled shortly after noon. The 120 Aven CI PR runs included 58 successes, 19 cancellations, 41 requiring action and two in progress. Of 33 successful client jobs, five had retried workflows and five had failing previews. Across attempts, five Mac client jobs failed and 18 were cancelled. Seven of those cancellations had started and consumed 26m 02s. Of 47 main runs, 24 succeeded and 23 were cancelled. Keep unfinished, skipped and retried work separate from the latency sample.

Use the [CI timing report](RELEASING.md#required-checks-for-main) and [job timestamps](https://docs.github.com/en/rest/actions/workflow-jobs). Match PR workflows by head SHA, event and creation within 60 seconds. Measure from the earlier CI or preview creation to the last required job completion. For pushes use the CI gate alone. Use nearest-rank percentiles. Count only assigned runners for wait and execution. For occupancy, clip Mac execution intervals to the study window. Count a repeated job with the same run, name, start and end once across attempts. This excludes nine repeated intervals in the extended query. For queue overlap, count each waiting job's seconds separately. Figures describe a single day, with no Depot observations.
