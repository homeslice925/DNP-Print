# DNP Print

DNP Print is a native macOS photo printing app for the DNP DS620A. Drag in a batch of photos, adjust each crop, then print 4 × 6, 5 × 7 or 6 × 8. You can also compare color treatments, print calibration targets and check the remaining media count. The app processes photos locally and submits jobs only to a DS620 queue using the DNP driver.

## Build and install

Use macOS 15 or newer with the Xcode command line tools and Homebrew. From the project folder, run

```sh
brew install little-cms2
./build.sh install
open "$HOME/Applications/DNP Print.app"
```

The build links Little CMS statically and includes its license. Quit DNP Print before reinstalling. The DNP driver, ICC profiles and vendor documentation are separate downloads.

## First use

1. Disconnect the printer. Download the DS620A Mac driver from [DNP](https://www.dnpphoto.com/downloads?search=1&search_category=6&search_product=2&search_product_type=6) and follow the manufacturer’s installation instructions. If you saved `DNP Photo Printer Driver 5.2.7.pkg` in the local `Setup/` folder before running `./build.sh install`, **Set Up Printer** can open that installer directly. Check [DNP’s Mac driver listing](https://dnpphoto.eu/product/dye-sublimation-printers/ds620/) for OS compatibility.
2. Connect the printer by USB, power it on and wait for macOS to add the printer. If necessary, open **Printers & Scanners** and add the printer with the **Dai Nippon Printing DP-DS620** driver. The app checks for queues on launch, when activated and every ten seconds. Use the printer menu to refresh or choose between multiple DS620 printers.
3. Choose **Loaded roll** to match the installed paper and ribbon. This is a manual setting and is remembered between sessions.

## Print a batch

**Profile · C** is the default. Drop in your photos and print. C starts with **High** quality and **Glossy** finish. It uses the embedded camera JPEG for compatible RAW files with a large enough preview. Otherwise it uses the normal image rendering. It checks each photo separately, lifting shadows in darker scenes and applying mild vibrance and contrast to brighter ones. The printer conversion uses **DS620_cAM** with midtones +14 and shadows +9. Regular photo prints have no test labels.

To switch, click the profile button or press **⌘K**, choose a **Printer profile** and click **Apply to Photos**. Choose **C · Auto** to restore C for the whole batch, including any individually overridden photos. Your crop and rotation stay in place. The app remembers your choice. Editing C’s ICC sliders switches to a custom ICC. An exported ICC file contains only the printer correction. The automatic photo adjustments run inside DNP Print.

Drag image files from Finder or press **⌘O**. The size, finish, quality and copies per photo apply to every photo in the window. The app confirms the total number of prints before submitting a job. Check **Print Center** for progress or to cancel a queued job.

| Finished size | Loaded roll | How to finish |
| --- | --- | --- |
| 4 × 6 | 4 × 6 or 6 × 8 | The printer cuts each print. |
| 5 × 7 | 6 × 8 | Choose **Corner · 2 cuts** or **Center · 4 cuts**. |
| 5 × 7 | 5 × 7 | Use the matching media and spacers for native output. |
| 6 × 8 | 6 × 8 | The printer cuts each print. |

For **5 × 7 on a 6 × 8 roll**, **Corner · 2 cuts** places the print in the upper left. With the photo upright, keep the top and left factory edges. Cut along the photo side of each gray guide to remove one inch from the right and one inch from the bottom. Either cut can go first. For equal margins, choose **Center · 4 cuts** and trim at the corner marks. The app remembers your choice for future batches.

Select a thumbnail or use the arrow keys. **Fill** crops to the frame. Drag to reposition and use the slider to zoom. **Fit** preserves the image and can leave white margins. **Auto** follows the photo orientation. Rotation, orientation, framing and zoom apply to the selected image. Leave some room around important details for borderless overprint and physical cutter tolerances.

**Save PDF** creates one actual-size page per photo, regardless of copy count. The 5 × 7 trim layout uses a 6 × 8 page. If printing a saved PDF, use actual size. Keep originals available until the job has been prepared. Clearing a batch leaves original photos untouched.

## Dark photos and labeled comparisons

When using another profile, choose **Fix Dark Photos** in the main window to check the current batch. The app uses the average and upper-mid brightness of each image to decide how much to lift dark areas. It skips brighter photos and photos with manual color changes. It uses the camera JPEG embedded in a RAW file when available at sufficient resolution. **Undo Dark Fix** restores the earlier color while keeping your crops. Review intentionally dark scenes before printing. The batch correction never applies the yellow preset.

Choose **Compare Prints** above the main preview for a single photo. With a compatible RAW file, A shows the macOS RAW rendering, B uses the embedded camera JPEG, and C adds adjustable corrections to the camera rendering. For other files, A is the original, B has a mild contrast and vibrance adjustment, and C is adjustable. Choose **Auto** for a starting point, **Vivid yellow** for a stronger yellow preset, or set the sliders yourself. Select A, B or C and use the indicated button to apply that version to this photo only. The original stays unchanged.

**Print 1 Comparison** puts all three labeled versions on a single sheet. The header records the filename, profile, finish, quality and any ICC adjustments. Each version has its own label and adjustment values below it. This uses the current profile consistently, even if the profile itself includes shadow or midtone changes. The miniatures use preview-resolution images. The regular print uses the full selected source up to the app’s 8192-pixel limit. Printed color can differ from the preview.

## Match the printer to the screen

Open **Print Color** (⌘K). For standard DNP media in the US, start with **DS620_cAM**. Calibration charts use the selected chart mode without per-photo adjustments. Choose the actual media before starting. Leave finish, quality and viewing conditions unchanged between tests. Compare under even light, with screen white close to paper white. Temporarily disable display features that shift white balance, such as True Tone or Night Shift.

1. Choose **Device RGB** to see what the DS620 produces from literal RGB values. Choose **Base ICC** to measure the difference between normal profiled output and the screen targets. Click **Print 1 Chart** and confirm. Each test sends one page, separate from any photos or copy settings. The chart identifies its mode and contains 50 patches. The top two rows show the gray values beside their IDs.
2. Keep the matching chart mode selected. Click **A7**, adjust the right swatch under **Paper match** until it looks like A7 on paper, then click **Record Match**. Repeat for **B1** and **B5**. With Device RGB the left swatch shows the profile’s prediction. With Base ICC it shows the original screen target. Start with grays to avoid treating out-of-gamut colors as a general cast.
3. **Estimate Correction** fits a midtone and channel adjustment from your matches. **Lift dark prints** provides a quick alternative starting point. Use **Shadows** to lift dark detail independently. **Soft proof** changes the on-screen chart only. With an image selected, **Compare Photo** previews the original and estimated output side by side.
4. Print **Adjusted ICC** to check the result. **Apply to Photos** remembers the profile and adjustments for later jobs. **Export ICC Copy** saves the modified profile separately. Keep the source profile available. When using an exported profile, leave the sliders at zero to avoid applying the correction twice. **Use Printer Default** returns photo jobs to the original macOS print path. **Cancel** discards uncommitted changes and recorded matches.

The color-managed print path uses Little CMS to convert from sRGB into the selected RGB printer profile once. Device RGB skips that conversion. DNP Print submits a CUPS raster with the DNP driver’s page and finish settings and the optional driver adjustments disabled. Normal printer processing still applies. The exported profile changes the output tables in a compatible v2 RGB printer profile. Its original characterization tables remain in place. Visual matching is approximate and cannot replace measuring a profiling target. With an ICC active, **Save PDF** saves a screen soft proof. Print directly from the app for the selected printer conversion.

## Prints left

The main window shows the last reported remaining count, capacity and roll size for the selected queue. Hover over the count for the report time. The app reads the driver every ten seconds. After a batch or roll change, click the circular arrow while the printer is idle for a fresh supply query. This requests DNP’s ReportLevels command without printing a page. For 4 × 6 prints on the 6 × 8 roll, the smaller print count is an estimate. Set **Loaded roll** manually to match the actual paper even if the last report is old.

## Test

Run `./test.sh` for offline media, image orientation, crop, PDF, trim mark and CUPS raster tests. The script uses the installed DS620 printer description or extracts it from the official 5.2.7 installer in `Setup/`. With the DNP profiles installed, it also checks ICC export and reloading, supply counts, estimated adjustments, chart RGB values and one-sheet test jobs. To compare a file’s default C print raster against C in Compare Prints, run `DNP_TEST_PHOTO="/path/to/photo.CR2" ./test.sh`. The tests do not install the driver or submit a print job.

[DS620A specifications and media](https://dnpphoto.com/Portals/0/Resources/DNP_DS620A.pdf) · [Official US driver downloads](https://www.dnpphoto.com/downloads?search=1&search_category=6&search_product=2&search_product_type=6)
