#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p .build
if [[ ! -s .build/DS620.ppd ]]; then
    ppd="/Library/Printers/PPDs/Contents/Resources/DNP-DS620.ppd.gz"
    if [[ ! -r "$ppd" ]]; then
        installer="Setup/DNP Photo Printer Driver 5.2.7.pkg"
        if [[ ! -r "$installer" ]]; then
            echo "Install the DNP Mac driver or place the official installer at $installer to run the print tests." >&2
            exit 1
        fi
        temp="$(mktemp -d)"
        trap 'rm -rf "$temp"' EXIT
        pkgutil --expand-full "$installer" "$temp/pkg"
        ppd="$temp/pkg/dnpDriver.pkg/Payload$ppd"
    fi
    gzip -dc "$ppd" > .build/DS620.ppd.tmp
    mv .build/DS620.ppd.tmp .build/DS620.ppd
fi
source ./compile-color.sh
swiftc -import-objc-header Sources/CUPS.h Sources/{Printer,Photo,ColorEngine,ColorChart,Raster,Supply,Comparison,Studio}.swift Tests/*.swift "${color_objects[@]}" -lcups -o .build/checks
.build/checks
# Convert the job files locally, stopping before the device filter.
check_raster() {
    local job="$1" media="$2" dpi="$3" pixels="$4"
    /usr/sbin/cupsfilter -p .build/DS620.ppd -i application/pdf -m application/vnd.cups-raster \
        -o "PageSize=$media" -o Cutter=Normal -o Finish=Matte -o "Resolution=$dpi" \
        -o sides=one-sided -o print-scaling=none ".build/print-$job.pdf" \
        > /dev/null 2> ".build/$job-$dpi.log"
    grep -q "cupsWidth=${pixels%x*}, cupsHeight=${pixels#*x}" ".build/$job-$dpi.log"
    echo "$job $dpi raster verified at $pixels"
}
check_raster 4x6-4x6 dnp6x4 300x300dpi 1844x1240
check_raster 4x6-6x8 dnp6x4 300x600dpi 1844x2480
check_raster 5x7-5x7 dnp5x7 300x300dpi 1548x2138
check_raster 5x7-6x8 dnp6x8 300x300dpi 1844x2436
check_raster 6x8-6x8 dnp6x8 300x600dpi 1844x4872
