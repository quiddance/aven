# Intel Mac continuous integration

Run **Intel Mac builds** on the public Aven revision to exercise the native Swift suites, Custos, guardian, updater, ad blocker, VPN, Folio editor and public example modules. This includes the existing **Intel component tests**. Those can also run independently. Jobs use standard GitHub Intel Macs, check native hardware and fetch public dependencies at the reviewed pins. They upload no builds. A green result covers these components only. The full Chromium browser still needs an engine, a signed installer and native update verification.

## Protected integrations

**Protected Mac integration** is a separate manual workflow. Set up two GitHub environments restricted to the main branch and require maintainer review. Review the exact main commit and approved inputs before approving each run. Keep all read access scoped to the single intended repository. Never enter a credential, private URL or revision as a workflow input. Disable debug logging. No pull request, fork, retry or automatic dispatch may run an integration.

- **modules** uses the macos-intel-modules environment. Set MODULE_REPOSITORY, MODULE_REVISION and MODULE_READ_TOKEN as environment secrets. Supply a first-party repository, a reviewed full commit ID and a read-only Contents credential. Its build adapter must support configuring the public Aven module kit, compiling both development variants and verifying their linkage. The fetch step alone receives the credential. The module runs without signing access. Release builds still exclude development services.
- **notarize** uses macos-intel-signing. Supply SIGNER_REPOSITORY, SIGNER_REVISION and SIGNER_READ_TOKEN for a reviewed first-party signing adapter with Contents and Actions read access. Set REHEARSAL_RUN and REHEARSAL_RECEIPT to the approved assembly run ID and independently checked SHA-256 of its build receipt. The adapter must verify the unsigned app, its sources, architecture and rehearsal identity before signing. Only the final step receives the test Developer ID certificate, password and notary API credentials through TEST_P12_BASE64, TEST_P12_PASSWORD, TEST_NOTARY_KEY_BASE64, TEST_NOTARY_KEY_ID and TEST_NOTARY_ISSUER. Set TEST_APPLE_TEAM_ID as an environment secret. Configure only the approved test credentials.

The jobs run on separate disposable machines. The workflow discards private tool output and never uploads build folders, logs, symbols, installers or caches. Check the approved inputs and reproduce failures in a private workspace. Notarization submits test binaries to Apple. It does not create a release, update a feed or install a browser.

## Basis

QUI-488, 30 December 2026. Based on the public Aven build at e3e5300c, the [module contract](../modules/README.md), [Folio pins](../tools/folio-eidos/pins.json), [GitHub environment controls](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) and [secure workflow guidance](https://docs.github.com/en/actions/reference/security/secure-use). See tools/intel_ci.py, tools/mac_integration.py and tools/tests/test_intel_ci.py.

## Native signed rehearsal

QUI-488, 30 December 2026. The existing public native check and the protected signing contract above are the implementation basis. The separate **Signed Intel rehearsal** consumes the SHA-256 of a reviewed private Intel package for engine 51453000094. It runs only from protected main under the maintainer account. A fresh dispatch is required. Never put a credential, URL or private repository name in the dispatch form.

Assembly and the example integration run on separate Intel machines. The assembler reports the receipt and package hashes. Before approving notarization, independently verify both against the private transfer and check the source and controller pins. Set HOSTED_RUN and HOSTED_RECEIPT in the signing environment for this run. A different run or receipt fails before signing. The signer fetches the independent HOSTED_SIGNER_REVISION through the existing read-only signing adapter credentials. Apple secrets reach just the signing step. The test app and DMG go to Apple for notarization.

The two environments use separate temporary transfer roles bound to the reusable worker, main, repository and maintainer. The build role reads the approved engine and exchanges unsigned or verified packages. Only the signer writes signed packages. Each transfer uses a run-specific private key, a create-only write and SHA-256 verification. Temporary objects use the one-day expiration policy. No public artifacts, release or update feed are produced.

Separate native runners verify the signed installer, relinking, browser smoke, rollback and the automatic upgrade with release notes. Only a successful final result counts. This rehearsal targets the pinned Intel test build. It does not approve redistribution, qualify Apple silicon or change scheduled builds.
