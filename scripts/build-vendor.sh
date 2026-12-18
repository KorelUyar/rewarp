#!/bin/zsh
# Builds the two things macOS can't write itself, from their official sources, pinned by checksum, universal, macOS 14+:
#   Vendor/lame        the LAME program (LGPL). A separate program in the app, so anyone can replace it.
#   Vendor/webp        libwebp as a static library with headers (BSD).
# Needs the network once. The result is not in git.
set -euo pipefail
cd "$(dirname "$0")/.."
R="$PWD"; V="$R/Vendor"; W="$R/.build/vendor2"
[[ "$(cat "$V/stamp" 2>/dev/null)" == 3 ]] && { echo "Vendor is there"; exit 0; }
export DEVELOPER_DIR=/Library/Developer/CommandLineTools SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk MACOSX_DEPLOYMENT_TARGET=14.0
mkdir -p "$W" "$V/lame" "$V/webp/lib"
get() {   # name url sha256
  [[ -f "$W/$1.tar.gz" ]] || curl -fsSL --proto '=https' -o "$W/$1.tar.gz" "$2"
  echo "$3  $W/$1.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "error: checksum of $1" >&2; exit 1; }
}
get lame https://downloads.sourceforge.net/project/lame/lame/4.1/lame-4.1.tar.gz 9e429838b6f7d222c1c8b13aba22adf51a3dbb5e85ef835a1a9dc3d17967bb11
get webp https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-1.6.0.tar.gz e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564
for a in arm64 x86_64; do
  H=$([[ $a == arm64 ]] && echo aarch64 || echo x86_64)-apple-darwin
  for n in lame webp; do
    B="$W/$n-$a"; [[ -f "$B/.done" ]] && continue
    mkdir -p "$B"; tar -xzf "$W/$n.tar.gz" -C "$B" --strip-components 1
    O=(--host=$H --disable-shared --enable-static --prefix="$B/out")
    [[ $n == lame ]] && O+=(--disable-gtktest --disable-decoder --with-fileio=lame am_cv_func_iconv=no ac_cv_lib_termcap_initscr=no ac_cv_lib_ncurses_initscr=no ac_cv_lib_curses_initscr=no) || O+=(--enable-libwebpmux --disable-libwebpdemux --disable-png --disable-jpeg --disable-tiff --disable-gif --disable-gl --disable-sdl --disable-wic)
    (cd "$B" && CC="clang -arch $a" CFLAGS="-O2" ./configure $O >configure.out 2>&1 && make -j8 >make.out 2>&1 && make install >install.out 2>&1) || { tail -20 "$B"/*.out; exit 1; }
    touch "$B/.done"
  done
done
lipo -create "$W/lame-arm64/out/bin/lame" "$W/lame-x86_64/out/bin/lame" -output "$V/lame/lame"; strip "$V/lame/lame"
cp "$W/lame-arm64/COPYING" "$V/lame/LICENSE"
for l in libwebp libsharpyuv libwebpmux; do lipo -create "$W/webp-arm64/out/lib/$l.a" "$W/webp-x86_64/out/lib/$l.a" -output "$V/webp/lib/$l.a"; done
cp -R "$W/webp-arm64/out/include" "$V/webp/"; cp "$W/webp-arm64/COPYING" "$V/webp/LICENSE"
lipo -archs "$V/lame/lame"; lipo -archs "$V/webp/lib/libwebp.a"; otool -L "$V/lame/lame"
# Open fonts with exactly the widths of Calibri and Cambria (SIL Open Font License), for Macs without Office.
mkdir -p "$V/fonts"; G=https://raw.githubusercontent.com/google/fonts/ff5f6bca9517e1875f133deba6cc680c1212a936/ofl
while read -r sum name; do
  [[ -f "$V/fonts/$name" ]] || curl -fsSL --proto '=https' -o "$V/fonts/$name" "$G/${(L)name%%-*}/$name"
  echo "$sum  $V/fonts/$name" | shasum -a 256 -c - >/dev/null || { echo "error: checksum of $name" >&2; exit 1; }
done <<'FONTS'
ae3cb2dcbc925809dd29d2a44e9802211cab66be541bacbfc9c08c74b27c3742 Caladea-Bold.ttf
ccabaa7b7e2fdf253d2b1a5fa699dd8a3df8d835a9eb285ad82631a677eb76c0 Caladea-BoldItalic.ttf
4359a8e24f748b6447b1ff6d7a174febe70961d29f8bb8634b56dacd740a3deb Caladea-Italic.ttf
f1e899278b7b4491aba5b6a8253c4b04c050cc59b21865be5c37559a775153cd Caladea-Regular.ttf
bb5d20f79b82599ec72983597437373a80f2d2085fa91fc144fd74e876a594db Carlito-Bold.ttf
b32928186c119599e03ca6a1ffc680fdcb7fac95772f4b95d989cf6cd3861517 Carlito-BoldItalic.ttf
0b019225e58d702bfedcbd35c21696769f8ee115cb6343f84c2f240312450d1c Carlito-Italic.ttf
f6418f708baede9789daef5d458c0f53d2a888af9820e8062934e504fedc6595 Carlito-Regular.ttf
FONTS
for f in carlito caladea; do curl -fsSL --proto '=https' -o "$V/fonts/$f-OFL.txt" "$G/$f/OFL.txt"; done
echo 3 > "$V/stamp"
