#!/usr/bin/env bash
# Build pokeemerald as a native PS Vita homebrew (.vpk).
# Requires: VitaSDK (arm-vita-eabi-*), SDL2 for Vita installed in $VITASDK,
# and the host tools/assets already generated (run `make -f Makefile_pc linux` once).
set -euo pipefail

: "${VITASDK:=/usr/local/vitasdk}"
export PATH="$VITASDK/bin:$PATH"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build/vita"
JOBS="${JOBS:-$(nproc)}"
CC=arm-vita-eabi-gcc
AS=arm-vita-eabi-as
LD=arm-vita-eabi-ld
OBJCOPY=arm-vita-eabi-objcopy

TITLE_ID="${TITLE_ID:-PKEM00001}"
APP_TITLE="${APP_TITLE:-pokeemerald}"
VERSION="${VERSION:-01.00}"
# LiveArea assets (icon0.png + livearea/contents/*). Override with your own
# folder, e.g. LIVEAREA_DIR=~/my_livearea ./build_vita.sh
LIVEAREA_DIR="${LIVEAREA_DIR:-$(cd "$(dirname "$0")" && pwd)/vita/sce_sys}"

DEFS="-DNONMATCHING -DPORTABLE -DPLATFORM_SDL2 -DRENDERER_FAST_DRAW -DMODERN=1 -DUBFIX"
INC="-iquote $ROOT/include -iquote $ROOT/gflib -I$ROOT -I$ROOT/sound -I$VITASDK/arm-vita-eabi/include"
CFLAGS="-O3 -mcpu=cortex-a9 -mtune=cortex-a9 -std=gnu99 -fsigned-char -fno-strict-aliasing -fno-builtin -fpermissive -Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types -Wno-builtin-declaration-mismatch -w"

mkdir -p "$OUT"
cd "$ROOT"

# ---------- host tools + game assets (graphics, maps, sounds, music) ----------
echo "[vita] building host tools and generating assets"
make -f Makefile_pc NATIVE_LINUX=1 vita-assets -j"$JOBS" > "$OUT/assets.log" 2>&1 || { tail -30 "$OUT/assets.log"; exit 1; }

# ---------- C sources ----------
compile_c() {
    set -eo pipefail
    src="$1"
    rel="${src#./}"
    obj="$OUT/c/${rel%.c}.o"
    [[ -f "$obj" && "$obj" -nt "$src" ]] && return 0
    mkdir -p "$(dirname "$obj")"
    $CC -E -std=gnu99 $INC $DEFS "$src" -o "${obj%.o}.i"
    "$ROOT/tools/preproc/preproc" "${obj%.o}.i" "$ROOT/charmap.txt" > "${obj%.o}.pp.c"
    $CC $CFLAGS $INC $DEFS -c -x c "${obj%.o}.pp.c" -o "$obj" 2> "${obj%.o}.log" || { cat "${obj%.o}.log"; return 1; }
}
export -f compile_c
export OUT ROOT CC INC DEFS CFLAGS

find src $( [ -d gflib ] && echo gflib ) -name '*.c' ! -name '*.inc.c' ! -path 'src/platform/voxel/*' | sort > "$OUT/c_sources.txt"
echo "[vita] compiling $(wc -l < "$OUT/c_sources.txt") C files with $JOBS jobs"
xargs -a "$OUT/c_sources.txt" -P "$JOBS" -I{} bash -c 'compile_c "$@"' _ {}

# ---------- data / song assembly ----------
SPECIAL_IDS="$OUT/special_ids.inc"
awk '/^[[:space:]]+def_special[[:space:]]/ { printf ".set SPECIAL_%s, %d\n", $2, id++ }' data/specials.inc > "$SPECIAL_IDS"
export SPECIAL_IDS AS

assemble_data() {
    set -eo pipefail
    src="$1"
    obj="$OUT/asm/${src%.s}.o"
    [[ -f "$obj" && "$obj" -nt "$src" ]] && return 0
    mkdir -p "$(dirname "$obj")"
    if [[ "$src" == sound/songs/* ]]; then
        sed -e 's/\.4byte/\.word/g;s/\.2byte/\.short/g' "$src" > "${obj%.o}.s"
        $AS -march=armv7-a -I"$ROOT/sound" -o "$obj" "${obj%.o}.s"
    else
        { printf '.include "%s"\n' "$SPECIAL_IDS"
          "$ROOT/tools/preproc/preproc" "$src" "$ROOT/charmap.txt" | cpp -I"$ROOT/include" -DMODERN=1 -DPORTABLE -DUBFIX | "$ROOT/tools/preproc/preproc" -ie "$src" "$ROOT/charmap.txt"
        } > "${obj%.o}.s"
        $AS -march=armv7-a -I"$ROOT" -I"$ROOT/sound" -o "$obj" "${obj%.o}.s"
    fi
}
export -f assemble_data

ls data/*.s sound/songs/*.s sound/songs/midi/*.s | sort > "$OUT/asm_sources.txt"
echo "[vita] assembling $(wc -l < "$OUT/asm_sources.txt") data/song files"
xargs -a "$OUT/asm_sources.txt" -P "$JOBS" -I{} bash -c 'assemble_data "$@"' _ {}

echo "[vita] merging game data"
$LD -r -o "$OUT/game_data.tmp.o" $(sed "s#^#$OUT/asm/#; s#\.s\$#.o#" "$OUT/asm_sources.txt")
$OBJCOPY --rename-section .rodata=.data,alloc,load,data,contents "$OUT/game_data.tmp.o" "$OUT/game_data.o"

# ---------- link ----------
echo "[vita] linking"
C_OBJS=$(sed "s#^#$OUT/c/#; s#\.c\$#.o#" "$OUT/c_sources.txt")
VITA_LIBS="-L$VITASDK/arm-vita-eabi/lib -lSDL2 -lSceGxm_stub -lSceDisplay_stub -lSceCtrl_stub -lSceAppMgr_stub -lSceAppUtil_stub -lSceAudio_stub -lSceAudioIn_stub -lSceSysmodule_stub -lSceIofilemgr_stub -lSceCommonDialog_stub -lSceTouch_stub -lSceHid_stub -lSceMotion_stub -lScePower_stub -lSceProcessmgr_stub -lSceKernelDmacMgr_stub -lpthread -lm -lc"
link_elf() {
    $CC -Wl,-q -Wl,-z,max-page-size=0x10000 -o "$OUT/pokeemerald.elf" $C_OBJS "$OUT/game_data.o" $1 $VITA_LIBS
}
link_elf ""
# vita-elf-create needs a few KB free between the text and data segments;
# if the text segment ends too close to the page boundary, relink with padding.
gap=$(arm-vita-eabi-readelf -lW "$OUT/pokeemerald.elf" | python3 -c 'import sys; L=[l.split() for l in sys.stdin if l.split()[:1]==["LOAD"]]; print(int(L[1][2],16)-int(L[0][2],16)-int(L[0][4],16))')
if (( gap < 0x2000 )); then
    echo "[vita] segment gap $gap too small, padding text segment"
    printf 'const char vita_segment_pad[0x3000] __attribute__((used)) = {1};\n' > "$OUT/pad.c"
    $CC -c "$OUT/pad.c" -o "$OUT/pad.o"
    link_elf "$OUT/pad.o"
fi

# ---------- package ----------
echo "[vita] packaging"
vita-elf-create "$OUT/pokeemerald.elf" "$OUT/pokeemerald.velf"
vita-make-fself -c "$OUT/pokeemerald.velf" "$OUT/eboot.bin"
vita-mksfoex -s TITLE_ID="$TITLE_ID" -d ATTRIBUTE2=12 -s APP_VER="$VERSION" "$APP_TITLE" "$OUT/param.sfo"
PACK_ARGS=(-s "$OUT/param.sfo" -b "$OUT/eboot.bin")
if [[ -d "$LIVEAREA_DIR" ]]; then
    while IFS= read -r f; do
        PACK_ARGS+=(-a "$f=sce_sys/${f#$LIVEAREA_DIR/}")
    done < <(find "$LIVEAREA_DIR" -type f)
fi
vita-pack-vpk "${PACK_ARGS[@]}" "$ROOT/pokeemerald.vpk"
echo "[vita] done -> $ROOT/pokeemerald.vpk"
