# Pinned Chromium desktop builds

See the [Linux](../linux/README.md#build-and-run) and [Windows](../windows/README.md#build-and-run) build instructions for the initial configuration.

To refresh Aven's patches and source overlay in a tuned checkout, first stop any build or generation jobs using that checkout. From the Aven repo, run the stage command for the same platform and architecture as the existing output.

```sh
python3 platforms/desktop/build.py /path/to/chromium/src linux --arch arm64 --stage-only --preserve-gn-args
```

Use `windows` in place of `linux` for the Windows checkout, and use `python` if that is your Python executable. The command requires an existing regular `args.gn` in the selected output and leaves its bytes and modification time intact. It applies pending patches and refreshes the overlay, then exits. Resume with that checkout's pinned build tools and existing configuration.
