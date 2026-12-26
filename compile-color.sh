# Sourced by the build and offline tests.
lcms="$(brew --prefix little-cms2)"
clang -O2 -mmacosx-version-min=15.0 -Wno-deprecated-declarations -I"$lcms/include" -c Sources/ColorBridge.c -o .build/ColorBridge-$$.o
color_objects=(.build/ColorBridge-$$.o "$lcms/lib/liblcms2.a")
