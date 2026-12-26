# DNP Print project notes

This is an independent SwiftUI and AppKit utility for the DS620A. See [README.md](README.md) for the operator workflow and prerequisites.

## Development

- Run `./build.sh` to build and verify the app. Use `./build.sh install` to install it in the current user’s Applications folder.
- Run `./test.sh` to verify layout, media handling, profiles and CUPS raster output without using paper. Keep installers, ICC files, photos and local memory out of Git.
- Use the authenticated GitHub CLI for GitHub operations and Git for local history and pushes.

## Printing decisions

- `Photo.swift` shares one layout in inches across preview, PDF and print. For 5 × 7 on a 6 × 8 roll, the default corner placement keeps the upper and left factory edges when viewed upright. Keep guide ink outside the finished image. Native 5 × 7 uses its own media.
- `Studio.swift` remembers the printing profile. C starts with glossy, high quality and DS620_cAM with midtones +14 and shadows +9. `Comparison.swift` chooses a suitable embedded camera JPEG for RAW files and applies exposure-dependent edits before printer conversion.
- Portrait changes framing. A bright background can suppress automatic shadow lift. For backlit portraits, a tested starting point for version C is shadows 35, contrast 0, vibrance 12 and yellow 0. Apply it to the individual photo as needed.
- `Raster.swift` and `ColorEngine.swift` convert profiled photos once. Device RGB bypasses the ICC transform. Keep calibration and comparison labels off regular prints.
- `Supply.swift` reads driver reports. The refresh button requests ReportLevels. A 6 × 8 roll’s remaining 4 × 6 count is an estimate.
