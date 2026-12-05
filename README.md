# Carafe engine

The Wine engine [Carafe](https://github.com/brokenbells/carafe) runs Windows programs with: Wine
with CodeWeavers' CrossOver changes, built for macOS, plus DXMT, DXVK and MoltenVK for graphics.

Everything here is written from scratch. Inputs are pinned by version and SHA-256 in
[`versions.env`](versions.env); the build stops if any download differs.

## How it's built

- **Sources:** CodeWeavers' published CrossOver sources (`crossover-sources-26.3.0.tar.gz`).
- **Unix side:** x86_64, built under Rosetta on GitHub's `macos-26` runners for macOS 15 and
  later. The libraries it links (GnuTLS, FreeType, SDL2 and their dependencies) are built from
  pinned sources, since Homebrew no longer supports Intel; build tools come from the runner's
  Homebrew.
- **Media stack** (`scripts/build-media.sh`): video playback through Wine's `winegstreamer` and
  `winedmo`, LGPL only. FFmpeg is configured without `--enable-gpl`, `--enable-version3` or
  `--enable-nonfree`, with decoders, demuxers and parsers but no encoders, and VideoToolbox on.
  GStreamer comes with only the plugins Wine builds its pipelines from (decodebin, app,
  audio/video conversion, the MP4, Matroska, AVI and WAV demuxers, parsers and gst-libav), plus
  GLib, PCRE2, libffi and proxy-libintl. No x264, x265 or fdk-aac. Carafe points GStreamer at
  `Wine/lib/gstreamer-1.0` for engines that declare the `media` feature.
- **Tools** (`scripts/build-tools.sh`): `cabextract`, built universal into `Tools/bin`, which
  Carafe puts on winetricks' `PATH` so Components works without Homebrew. GPL-3.0, a separate
  program; its source is attached to each release.
- **Windows side:** i386 and x86_64 DLLs, built with mingw-w64.
- **Bundling:** the libraries Wine needs are copied in and every reference rewritten
  to `@rpath`, so the folder works wherever Carafe puts it.

## Release gates

`scripts/gates.sh` fails the build if any of these don't hold: no absolute paths outside the
system; every library loads; the 32-bit Windows half is present; Windows DLLs carry no debug
sections; nothing needs a macOS newer than 15.0; every bundled library is on the license
allow-list, and FFmpeg's own license string says LGPL; GStreamer finds every element Wine uses in
the bundled plugins; and Wine runs: `wine --version`, a fresh prefix, Notepad opens a window, and
Media Foundation decodes an H.264 video (made on the runner with AVFoundation), DXMT loads in
place of Wine's own Direct3D 11 and reaches feature level 11_0 (64- and 32-bit), DXVK creates a
Direct3D 11 device at 11_0 and Wine's own Direct3D 9 a hardware device (64- and 32-bit), downloads
work over HTTP and HTTPS, one at a time and 24 at once through WinINet, and `winetricks -q
vcrun2022` installs Microsoft's runtime with only the engine's own tools (no Homebrew).

## License

The build scripts are MIT ([LICENSE](LICENSE)). The engine's components keep their own
licenses; see [NOTICE](NOTICE).

## Engine feed

Carafe learns which engines exist from [`docs/engines.json`](docs/engines.json), published at
`https://brokenbells.github.io/carafe-engine/engines.json` with its Ed25519 signature next to it
(`engines.json.sig`). Carafe has the public key built in and ignores a list that doesn't verify.
The private key lives only in the publisher's login Keychain.

To publish an engine: add its entry (id, display name, archive URL, SHA-256, size, channel,
published date and, if needed, `minimumAppVersion`), then

```sh
swift tools/feed-key.swift sign docs/engines.json
```

and commit both files. Carafe only moves forward: to roll back, publish the older build under a
newer id rather than removing an entry.

## Carafe's patches

Applied in order from [`patches/`](patches) on top of CodeWeavers' sources:

- `0001-kernelbase-extra-arguments.patch`: when a process starts an executable,
  `HKCU\Software\Wine\AppDefaults\<exe>` value `ExtraArguments` is appended to its command line
  (not for Chromium child processes, `--type=`). Carafe's recipes use it to give a program's
  helpers the flags Wine needs, such as `--disable-gpu --single-process` for Steam's web helper, which otherwise
  draws a black window on macOS. A release gate checks it.
- `0002-ntdll-dll-path-first.patch`: folders in `WINEDLLPATH_FIRST` (colon-separated) are searched
  for builtin DLLs before Wine's own (`WINEDLLPATH` comes after). DXMT's DLLs are Wine builtins,
  so Carafe uses it to load them from `Libraries/DXMT` for bottles set to DXMT only, instead of
  replacing Wine's Direct3D for every bottle. A release gate checks it.
