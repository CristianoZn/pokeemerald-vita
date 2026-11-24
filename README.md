# Pokémon Emerald for PS Vita

**A native PlayStation Vita port of the Pokémon Emerald decompilation.** No emulator: the game's C code runs directly on the console at a steady 60 fps.

The game's C code is compiled for the Vita's ARM Cortex-A9 CPU with VitaSDK, and an SDL2 layer stands in for the GBA hardware: video, sound, input and save memory.

This port builds on [pokeemerald-multiplatform](https://github.com/gradenGnostic/pokeemerald-multiplatform), which in turn builds on the [pret/pokeemerald](https://github.com/pret/pokeemerald) decompilation and the PC/SDL2 port by Kurausukun, NT_x86, Normmatt, camthesaxman and others. The Vita-specific work is described below. The upstream project's own README (Windows, Linux, Android) is in [docs/MULTIPLATFORM.md](docs/MULTIPLATFORM.md).

> **No ROM and no prebuilt `.vpk` are distributed here.** Like the decompilation it is based on, the repository contains the game's source code and the data extracted from it, but you build the package yourself.

## Features

- Native ARMv7 build packaged as a `.vpk` with its own LiveArea bubble
- Full-screen 960×544 output, plus an optional original 3:2 mode
- Native 48 kHz audio: the mixer produces 800 samples per frame, so nothing is resampled at runtime
- A steady 60 fps on stock hardware. Measured on device: about 9.3 ms of rendering and 1.4 ms of VBlank/audio per 16.7 ms frame.
- Save data in `ux0:data/pokeemerald/`
- A Vita page in **Options → DISPLAY**:
  - **RUN BUTTON**: R or L also runs (like B, once you have the Running Shoes)
  - **CONFIRM**: CROSS (Cross confirms, Circle cancels) or CIRCLE (swapped, Japanese layout). The change takes effect immediately.
  - **SCREEN**: FULL (stretched) or ORIGINAL (3:2, pillarboxed)
  - **FILTER**: SHARP (nearest) or SMOOTH (linear)
  - **VOLUME**

### Controls

| Vita | GBA (CONFIRM = CROSS, default) | GBA (CONFIRM = CIRCLE) |
| --- | --- | --- |
| Cross / Triangle | A | B |
| Circle / Square | B | A |
| D-pad / left stick | D-pad | D-pad |
| L / R | L / R | L / R |
| Start / Select | Start / Select | Start / Select |

## Building

These steps were tested on Ubuntu 24.04. WSL2 on Windows should work as well.

1. Install the host tools:

   ```sh
   sudo apt install build-essential libpng-dev git cmake
   ```

2. Install [VitaSDK](https://vitasdk.org/) and set `VITASDK` (default `/usr/local/vitasdk`). Put `$VITASDK/bin` on your `PATH`.

3. Install SDL2 for the Vita. Either use `vdpm sdl2`, or build it from source with the VitaSDK toolchain:

   ```sh
   git clone -b release-2.30.x https://github.com/libsdl-org/SDL.git && cd SDL
   cmake -S . -B build-vita -DCMAKE_TOOLCHAIN_FILE=$VITASDK/share/vita.toolchain.cmake \
         -DCMAKE_INSTALL_PREFIX=$VITASDK/arm-vita-eabi -DCMAKE_BUILD_TYPE=Release
   cmake --build build-vita -j && cmake --install build-vita
   ```

4. Build the game:

   ```sh
   ./build_vita.sh            # -> pokeemerald.vpk
   ```

   The script builds the host tools, generates the game's graphics, maps and music from the repository, compiles everything for the Vita and packs the `.vpk`. Optional environment variables:

   | Variable | Default | Meaning |
   | --- | --- | --- |
   | `APP_TITLE` | `pokeemerald` | Name shown under the bubble |
   | `TITLE_ID` | `PKEM00001` | Vita title ID |
   | `LIVEAREA_DIR` | `vita/sce_sys` | Your own `icon0.png` and `livearea/contents/*` |
   | `JOBS` | `nproc` | Parallel jobs |

5. Copy the `.vpk` to the Vita (for example with VitaShell's USB mode) and install it. The console needs HENkaku/Enso.

## What changed for the Vita

- **`src/platform/sdl2.c`**: a `__vita__` platform branch:
  - SDL GameController input. The held physical buttons are mapped to GBA keys when the game reads input, so switching CONFIRM while a button is held cannot leave a key stuck.
  - full-screen window and fixed save/config paths
  - CPU/GPU clock set to the maximum normal frequencies
  - an event-driven main loop. The render thread blocks on a semaphore instead of busy-waiting, and releases the game thread before waiting for vsync, so game logic and presentation overlap.
  - BGR555 to ARGB conversion through a lookup table
  - a bounded audio queue
  - opt-in frame profiling: create `ux0:data/pokeemerald/perf_on` and timings go to `perf.txt`
- **`src/m4a.c`**: the PCM mixer runs at 800 samples per VBlank (48 kHz) on the Vita, instead of 701 (42.06 kHz), which the Vita audio hardware does not accept.
- **Renderer**: the Vita uses `RENDERER_FAST_DRAW`, about 2.4× faster than `RENDERER_EASY_DRAW` in our measurements.
- **`src/platform/mods/mod_manager.c`** (fixes all non-Linux builds): the RAM copies of the wild-encounter, species, move and item tables were only initialised in Linux builds. Other platforms dereferenced a NULL table when loading the first map. Found by symbolising a Vita core dump (`psp2dmp`).
- **`src/option_menu.c` and `include/platform.h`**: the Vita settings page. Plain-text choices get the standard colour prefix, so the selected value is highlighted instead of having its letters overwritten.
- **`build_vita.sh`, `Makefile_pc` (`vita-assets`) and `vita/sce_sys`**: the build pipeline and the original LiveArea artwork.

## Legal

Pokémon and all related names are trademarks of Nintendo, Creatures Inc. and GAME FREAK inc. This is an unofficial, non-commercial fan project, and it is not affiliated with or endorsed by any of them. Please support the official releases.
