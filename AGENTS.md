# Aven — Clean Implementation and Research Policy

Aven is an independently developed Chromium-based browser.

This policy governs research and implementation throughout this project. Requirements, research indexes, and links to the reference browser internals do not authorize use of prohibited material.

1. **Keep implementation independent.** When developing Aven, do not access or use proprietary third-party binary-analysis outputs, decompiled code, pseudocode, assembly, internal class declarations, object layouts, private method signatures, or extracted implementation details. Implementers receive reviewed behavioral requirements, not raw research outputs.

2. **REA is allowed for research, subject to the output boundary.** Research may use observable application behavior, user-facing documentation, screenshots, ordinary UI interaction, and REA. Code-informed analysis is permitted only in a separate research context that prevents proprietary implementation material from reaching implementation agents or being persisted locally. Convert findings into abstract behavioral descriptions before retaining or handing them off. If REA or its provider cannot enforce that boundary, use observation-only research instead; do not request implementation-level output.

   Do not save recovered source, pseudocode, assembly, private declarations, layouts, or other implementation extracts in this checkout, `.local`, temporary files, tool caches, evidence exports, logs, or locally stored chat transcripts. Ignoring a file in Git is not sufficient. This restriction concerns proprietary third-party material, not official Chromium source, Aven's own code, or appropriately licensed dependency source.

3. **Write behavioral specifications.** Describe user actions, visible results, transitions, state changes, and edge cases. Record what was observed, what is inferred, and what remains unverified. Validate code-informed findings against observable behavior or user-facing documentation before approving them for implementation. Do not describe or reconstruct the reference browser's proprietary implementation. Renaming symbols, translating pseudocode, or preserving recovered control flow is not behavioral abstraction.

4. **Implement independently.** Use official Chromium source and APIs, Apple platform APIs, and appropriately licensed dependencies. Choose Aven's own interfaces, data structures, algorithms, and ownership model from the behavioral requirements and those permitted sources.

5. **Use screenshots only as optional inspiration.** Screenshots show how an interface can work or look. They are not requirements, acceptance criteria (AC), pixel targets, or permission to copy assets or protected expression. Do not infer mandatory dimensions, colors, spacing, typography, icon shapes, layout, or animation timing from an image. Product requirements and AC must be stated independently in words; image-derived measurements do not become requirements merely by writing them down. This applies to existing references as well as new ones. Do not copy proprietary third-party assets, source code, internal resources, or expressive documentation. Independently author Aven's artwork, explanatory text, and visual design.

6. **Record provenance.** For each new behavioral specification and implementation, record the sources used in the relevant task notes or repository documentation. Include the source URL or artifact identity/version, research date, observed behavior, and implementation references where applicable. For REA research, record the tool, target/version, question, abstract behavioral result, and limitations without retaining prohibited extracts. Keep research and implementation provenance distinct.

7. **Retain behavioral research, not implementation extracts.** Retain only behavior supported by recorded UI observations, public documentation, or explicit Aven requirements; leave implementation-only inferences out. Do not retain raw extracts or documents reproducing them, including ignored local exports, or create local archives of prohibited material. Record source provenance and any exposure honestly. Content-free artifact metadata may be kept with local audit records; a separate cleanup document is not required.

8. **Review prior provenance honestly.** Previously implemented components require provenance review. Record unresolved exposure or authorship questions. Aven’s initial local development predates its first commit. Keep versioned provenance from the initial source import without inventing retrospective history. Do not claim that converting or removing research files establishes independent authorship.

9. **Record exposure and stop using the material.** If proprietary third-party implementation material is encountered during development, stop using it and record the exposure without reproducing the material: identify the source, date, person/agent or context exposed, and potentially affected work. Continue implementation only with reviewed behavioral requirements and permitted sources. Record any removal under rule 7; do not conceal the exposure.

10. **Check before publishing.** Run copyright, license, asset-provenance, trademark, and third-party dependency checks. Resolve permissions for proprietary components separately; successful playback, a local development opt-in, or owner approval does not establish a vendor license. Preserve unresolved findings and do not describe an unchecked release as cleared.

The goal is behavioral compatibility with the reference browser's useful features through independently authored implementation, not reconstruction of the reference browser's proprietary code. This policy does not itself establish clean-room provenance or legal clearance.

## UI behavior and design documentation

Read [docs/UI_BEHAVIOR.md](docs/UI_BEHAVIOR.md) and [DESIGN.md](DESIGN.md) before changing an Aven UI surface or the state, commands, or effects that drive it. Follow the platform-independent design principles in `DESIGN.md`.

In the same change, update `docs/UI_BEHAVIOR.md` for every observable addition, removal, or change. Cover entry and exit, actions and shortcuts, visibility and availability, focus and accessibility, normal and exceptional states, layout and appearance, animation and reduced-motion behavior, and any platform or capability differences that apply. Record the current implementation and verification basis with source and test references. Keep numeric values tied to the client that implements them. For a behavior-preserving refactor, check the relevant sections and refresh any affected references. Update `DESIGN.md` when an intentional design decision changes a cross-platform principle.

## Code style and checks

Follow [docs/CODE_STYLE.md](docs/CODE_STYLE.md) and the repository formatter/linter configurations for new and changed code. Install the development tools with `make setup-style`; use `make lint FILES="path ..."` and `make format-check FILES="path ..."` for your task's files. `make fix FILES="path ..."` applies safe Ruff fixes and formatting, then reports remaining lint findings; review all edits and run the relevant behavior tests.

This is a shared workspace with concurrent agents. Do not format or auto-fix another agent's files, run whole-project write commands during feature work, or clean up unrelated existing violations. Full-project read-only checks are available through `make check-style`; existing code has not been reformatted or baselined. Keep formatter changes scoped to files you own for the task, use justified rule-specific exceptions, and do not weaken shared rules to hide findings. No style checks run automatically during builds or commits.
