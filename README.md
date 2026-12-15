# Debs

Clean-room, open-source iOS app in the spirit of iosdump's Debs
(no code or assets copied — written from scratch in SwiftUI).

## Features

- **越狱源 (Repos)**: add APT jailbreak repo URLs, browse/search packages
  with icon, name, version, description; download `.deb` files.
  - Fetches `Release` + `Packages.xz` / `Packages.gz` / `Packages`
    (bzip2-only indexes are not supported — no decoder in Apple's
    Compression framework).
  - Index is always decoded as UTF-8 (lossy), so Chinese package names
    display correctly instead of mojibake; duplicate stanzas are removed.
- **Debs (Tool)**: import a `.deb`, unpack it (ar + tar, gzip/xz;
  zstd not supported), view/edit the `control` file, repack as `.deb`.
- **管理文件 (Files)**: downloaded / extracted / repacked files,
  share and delete.

iOS 15+. Distributed as an unsigned IPA — sign with your own certificate.

## Build

GitHub Actions (`.github/workflows/build.yml`) runs parser + deb
round-trip tests, builds with XcodeGen + xcodebuild (signing disabled),
and publishes `Debs-unsigned_<version>.ipa` to Releases.
