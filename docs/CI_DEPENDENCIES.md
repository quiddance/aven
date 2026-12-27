# Mac dependency checks

The 27 December 2026 CI review found independent Custos revisions across build jobs. Use the reviewed full commit IDs in `tools/folio-eidos/pins.json`. Every change to this manifest selects the Mac and Folio jobs. The build, tooling, native input checks, Swift scanner and manual Intel workflow use the same reader. The regular Mac job caches public Cargo downloads and release module files by SDK, compiler, architecture and inputs. Release artifacts and application binaries are outside this cache.

Before Intel qualification, run **Intel component tests** on the selected branch and record its resolved commit. Require all three jobs to pass on that revision. The workflow exercises the client and guardian, Custos, WebAuthn routing, ad blocking, VPN and media fixtures. It has read-only access and takes no signing or deployment inputs.

Sources include the Aven CI, Folio pin reader and platform tests at 7724d839, the maintainer's cost and dependency requirements and the component checks reviewed on 27 December 2026. The workflow definitions and `tools/tests/test_ci_plan.py` describe the selection rules.
