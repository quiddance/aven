# Offline snapshot review · QUI-548

Use the [suite runner](../../tools/desktop_snapshot_suite.py) with Python 3.10+
and a [pinned plan](desktop-snapshots.md#run-all-migration-groups-together)
covering both platforms. Keep all captures and reports in private storage
outside the checkout. Set PLAN to the canonical absolute plan path, PIN to
its independently recorded SHA-256 and MAIN to the full reference revision.
Set PRIVATE to an existing directory you own with mode 0700, separate from
the capture trees. Choose a new filename on every run.

```sh
python3 tools/desktop_snapshot_suite.py "$PLAN" --plan-sha256 "$PIN" \
  --main-revision "$MAIN" --html "$PRIVATE/review.html"
```

The runner still writes JSON to standard output. Exit 0 means all four
comparisons matched across every group. Exit 1 means at least one
comparison changed. Both produce the requested report. Exit 2 means the
inputs or export failed validation. Discard any incomplete output.
The preview accepts sRGB RGBA or BGRA with straight or premultiplied alpha.
The exporter limits decoded captures and masks together to 256 MiB and
embedded JSON to 64 MiB. For larger suites, omit `--html` and inspect the
complete JSON. Preserve the reviewed inventory.

## Read the report

Open the generated file offline with JavaScript enabled. It embeds the
synthetic captures, run identities and revision data. Treat it as private
evidence. No web server or external assets are needed.

Choose a group and check the main and candidate revisions. Each comparison
button summarizes all its states. The first two compare main with candidate
on the first and second runs. The last two compare each side with its own
repeat. Inspect repeat differences before attributing a change to a patch.

Groups with [linked interaction traces](desktop-snapshots.md#link-interaction-traces-to-a-group)
show the first trace difference for the selected comparison, even when the
images match. The checkpoint number refers to the entire ordered group.
The red mask and state table describe pixels only. Capture provenance
includes the journey requirements digest and all four trace digests.
Groups marked **Snapshots only** provide no linked interaction evidence.

- Select a state from the menu or table. The initial view selects the first
  changed group, comparison and state when available.
- Outside form fields, use the left and right arrows for adjacent states,
  1 through 4 for comparisons and N for the next pixel difference in that pair.
- Select **Actual size** to view one source pixel per CSS pixel. Scaled
  previews can hide individual changes. The red mask includes every pixel
  that differed in any stored channel. The maximum channel change uses
  the 0–255 scale. Bounds start at the top left and exclude the right and
  bottom coordinates.
- Expand **Capture provenance** for plan, requirements, manifest and frame
  digests, run IDs, build IDs, revisions and state metadata.

The [exporter](../../tools/desktop_snapshot_report.py) converts BGRA to RGBA
and reverses premultiplication for PNG display. Rounding and display color
management can affect previews. The [pixel comparator](../../tools/compare_desktop_pixels.py)
and mask use the original bytes including alpha. Keep those bytes and the
pinned manifests for independent checks. The report cannot promote a
baseline or establish browser behavior outside the supplied states.

## Sources and verification

The [template](../../tools/desktop_snapshot_report.html) follows the internal
QUI-548 synthetic Find review prototype (`aven-qui-548-locale/report.py`)
and Aven `ae8f8342` paired suite schema, reviewed 31 December 2026. It
uses group and frame metadata instead of fixed Find dimensions or group
names. The [export tests](../../tools/tests/test_desktop_snapshot_report.py)
exercise synthetic inputs, embedded images and content policy hashes.
Recompute the SHA-256 policy hashes after changing the inline style or
executable script. Keep the report data in the separate JSON block.
