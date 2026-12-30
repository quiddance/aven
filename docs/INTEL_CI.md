# Intel Mac continuous integration

Run **Intel Mac builds** on the public Aven revision to exercise the native Swift suites, Custos, guardian, updater, ad blocker, VPN, Folio editor and public example modules. This includes the existing **Intel component tests**. Those can also run independently. Jobs use standard GitHub Intel Macs, check native hardware and fetch public dependencies at the reviewed pins. They upload no builds. A green result covers these components only. The full Chromium browser still needs an engine, a signed installer and native update verification.

## Protected integrations

**Protected Mac integration** is a separate manual workflow. Restrict both environments to the main branch. Keep maintainer approval on macos-intel-modules. The macos-intel-signing environment has no per-run approval prompt. Review the exact main commit and inputs before dispatch. Keep all read access scoped to the single intended repository. Never enter a credential, private URL or revision as a workflow input. Disable debug logging. No pull request, fork, retry or automatic dispatch may run an integration.

- **modules** uses the macos-intel-modules environment. Set MODULE_REPOSITORY, MODULE_REVISION and MODULE_READ_TOKEN as environment secrets. Supply a first-party repository, a reviewed full commit ID and a read-only Contents credential. Its build adapter must support configuring the public Aven module kit, compiling both development variants and verifying their linkage. The fetch step alone receives the credential. The module runs without signing access. Release builds still exclude development services.
- **notarize** uses macos-intel-signing. Supply SIGNER_REPOSITORY, SIGNER_REVISION and SIGNER_READ_TOKEN for a reviewed first-party signing adapter with Contents and Actions read access. Set REHEARSAL_RUN and REHEARSAL_RECEIPT to the approved assembly run ID and independently checked SHA-256 of its build receipt. The adapter must verify the unsigned app, its sources, architecture and rehearsal identity before signing. Only the final step receives the test Developer ID certificate, password and notary API credentials through TEST_P12_BASE64, TEST_P12_PASSWORD, TEST_NOTARY_KEY_BASE64, TEST_NOTARY_KEY_ID and TEST_NOTARY_ISSUER. Set TEST_APPLE_TEAM_ID as an environment secret. Configure only the approved test credentials.

The jobs run on separate disposable machines. The workflow discards private tool output and never uploads build folders, logs, symbols, installers or caches. Check the approved inputs and reproduce failures in a private workspace. Notarization submits test binaries to Apple. It does not create a release, update a feed or install a browser.

## Basis

QUI-488, 30 December 2026. Based on the public Aven build at e3e5300c, the [module contract](../modules/README.md), [Folio pins](../tools/folio-eidos/pins.json), [GitHub environment controls](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) and [secure workflow guidance](https://docs.github.com/en/actions/reference/security/secure-use). See tools/intel_ci.py, tools/mac_integration.py and tools/tests/test_intel_ci.py.

## Native signed rehearsal

QUI-488, 30 December 2026. The existing public native check and the protected signing contract above are the implementation basis. The separate **Signed Mac rehearsal** consumes the SHA-256 of a reviewed private package for the selected Mac. It runs only from protected main under the maintainer account. A fresh dispatch is required. Never put a credential, URL or private repository name in the dispatch form.

Assembly and the example integration run on separate machines of the requested architecture. The assembler reports the receipt and package hashes. Before authorizing the receipt, independently verify both against the private transfer and check the source and controller pins. Set HOSTED_RUN and HOSTED_RECEIPT in the signing environment for this run before the signer starts. The job starts automatically after the example succeeds. A different run or receipt fails before signing. The signer fetches the independent HOSTED_SIGNER_REVISION through the existing read-only signing adapter credentials. Apple secrets reach just the signing step. The test app and DMG go to Apple for notarization.

The two environments use separate temporary transfer roles bound to the reusable worker, main, repository and maintainer. The build role reads the approved engine and exchanges unsigned or verified packages. Only the signer writes signed packages. Each transfer uses a run-specific private key, a create-only write and SHA-256 verification. Temporary objects use the one-day expiration policy. No public artifacts, release or update feed are produced.

Separate native runners verify the signed installer, relinking, browser smoke, rollback and the automatic upgrade with release notes. A fresh rehearsal requires all five stages. The rehearsal covers only the chosen build. It does not approve redistribution or change scheduled builds.

QUI-495, 30 December 2026. The native runner selection follows [desktop client builds](../.github/workflows/desktop-client.yml) and the pinned Aven source for each platform. Choose `macos-intel` for the original Intel engine or `macos-arm64` for Apple silicon. Use the matching staged engine digest for every dispatch, including rechecks. The worker checks hardware, runner architecture and package target. Neither path builds Chromium. Both use the same signing environment and run serially.

### Workflow review and verification retries

QUI-501 and QUI-488, 30 December 2026. The [workflow policy](../.github/workflows/workflow-policy.yml) runs actionlint and offline zizmor on pull requests to main. The mandatory ruleset requires a pull request and a successful workflow check. It has no exceptions. A second ruleset requires [owner review](../.github/CODEOWNERS) for automation and signing changes and dismisses stale approvals. Only the designated owner team can use its review exception during a PR merge. The same protections apply to the signing controller.

To recheck a signed test build before its private transfers expire, confirm the earlier protected main run passed assembly, example and notarization. Dispatch [Signed Mac rehearsal](../.github/workflows/intel-rehearsal.yml) with the reviewed staged package digest and all four recheck inputs. Use the previous run ID, the unsigned and signed archive SHA-256 values from that run, and its independently verified assembly receipt SHA-256. A corrected verifier may use a new staged digest for the same pinned engine. Leave all four recheck inputs empty for a fresh rehearsal.

A recheck runs only verification and upgrade. It reads the earlier signed and unsigned archives together and writes verification results under the new run ID. Record both run links and any previous failures. Only fixed diagnostic labels reach the public log. No signing credentials are requested during a recheck.
