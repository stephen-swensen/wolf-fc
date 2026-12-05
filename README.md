# Wolf-FC

<p align="center">
  <a href="screenshots/ss_001-display.png"><img src="screenshots/ss_001-display.png" width="24%" alt="Screenshot 1"></a>
  <a href="screenshots/ss_002-display.png"><img src="screenshots/ss_002-display.png" width="24%" alt="Screenshot 2"></a>
  <a href="screenshots/ss_003-display.png"><img src="screenshots/ss_003-display.png" width="24%" alt="Screenshot 3"></a>
  <a href="screenshots/ss_004-display.png"><img src="screenshots/ss_004-display.png" width="24%" alt="Screenshot 4"></a>
</p>

A feature-complete Wolfenstein 3D clone written in [FC](https://github.com/stephen-swensen/fc-lang), a modern systems programming language that transpiles to C11. Gameplay mechanics are faithful to the original — six episodes, every weapon, the original enemy AI and difficulty filtering, cheat codes, BJ-victory and per-episode endart cutscenes, the high-scores screen. Tested and running smoothly on native Linux and Windows (MSYS2 UCRT64).

The engine is software-rendered and software-mixed end-to-end: a DDA raycaster paints into a CPU framebuffer in pure FC, an emulated OPL2 (YM3812) FM synth and an in-process audio mixer drive the original's IMF music and AdLib + digitized SFX, and SDL2 is reduced to a thin host shim — open a window, blit one streaming texture per frame, surface keyboard events. No GPU shaders, no per-sprite textures, no `SDL_mixer` or `SDL_image`. The project doubles as a comprehensive demo of FC's capabilities: C interop, module system, manual memory management, and real-time systems work.

## Development Transparency

Wolf-FC was developed with heavy AI assistance — primarily **Anthropic's Claude Opus 4.5/6/7/8** driven through **[Claude Code](https://claude.com/claude-code)**. The human author (Stephen Swensen) designed the project, set direction, reviewed every change, drove architectural decisions, and took responsibility for correctness, style, and the licensing posture described below. The AI generated the bulk of the FC code, test scaffolding, and documentation under that direction.

This is disclosed up front because the project is also intended as a demonstration of what a well-directed human/AI collaboration can produce on a non-trivial systems programming task (FC is a niche language with no training-data precedent for a full raycasting engine), and because readers evaluating the code or using it as a reference for FC deserve to know how it was written.

## Requirements

- **FC compiler (`fcc`)** — must be on your `PATH`. See [Installing the FC compiler](#installing-the-fc-compiler) below if `command -v fcc` doesn't already work.
- **SDL2** development package
  - Debian/Ubuntu: `sudo apt install libsdl2-dev`
  - macOS: `brew install sdl2`
  - MSYS2: `pacman -S mingw-w64-ucrt-x86_64-SDL2`
- **C compiler** — gcc or clang with C11 support
- **Wolfenstein 3D data files** — `.WL6` files from a legitimate copy of Wolfenstein 3D (e.g. the Steam version). See [Required data files](#required-data-files) for the list and the supported layouts.

### Windows

**Playing:** download the latest `wolf-fc-setup-<version>.exe` from [GitHub Releases](https://github.com/stephen-swensen/wolf-fc/releases) and run it. The installer

- installs to `C:\Program Files\Wolf-FC\`, with optional desktop and Start Menu shortcuts and an Add/Remove Programs entry;
- bundles `SDL2.dll` and links against UCRT, so there is no MSYS2 / mingw runtime dependency on the target machine (Windows 10+, or Windows 7/8 with KB2999226);
- auto-detects a Steam copy of Wolfenstein 3D and offers its `base` folder as the data-files path; otherwise you Browse to any folder containing the `.WL6` files. The chosen path is recorded in `%USERPROFILE%\.wolf-fc\data_dir.txt`, which `wolf-fc.exe` consults on launch (step 2 in the search order below);
- proceeds with a soft warning if no `VSWAP.WL6` is at the chosen path — drop the files in later and the game starts working;
- on uninstall, only prompts about removing `.WL6` files that live *inside* `C:\Program Files\Wolf-FC\data\`. Files at a Steam path or any other folder you pointed it at are left untouched.

**Building:** from an [MSYS2](https://www.msys2.org/) UCRT64 shell with `mingw-w64-ucrt-x86_64-SDL2` installed, `make` produces `build/windows/wolf-fc.exe`. To package the redistributable installer end-to-end, `make installer` (still from MSYS2) invokes Inno Setup against `packaging/wolf-fc.iss` and writes `dist/wolf-fc-setup-<version>.exe`. Inno Setup 6 must be installed on the host (`winget install JRSoftware.InnoSetup`).

### Required data files

The eight `.WL6` files Wolf-FC needs:

```
VSWAP.WL6      Wall textures, sprites, and digitized sounds
MAPHEAD.WL6    Level header / offsets
GAMEMAPS.WL6   Level tile data (compressed)
AUDIOHED.WL6   Audio chunk offsets
AUDIOT.WL6     Music and sound data
VGADICT.WL6    VGAGRAPH Huffman dictionary
VGAHEAD.WL6    VGAGRAPH chunk offsets
VGAGRAPH.WL6   UI graphics + fonts + endart text
```

Wolf-FC searches for these files in three locations, in priority order:

1. **`$WOLF_FC_DATA_DIR`** (env override). Highest priority — useful for ad-hoc runs and CI: `WOLF_FC_DATA_DIR=/path/to/wl6 wolf-fc`. On MSYS2/Windows, use a Windows-style mixed path (e.g. `C:/msys64/home/me/wl6`) since the binary's `fopen()` is a Windows C-runtime call that doesn't translate POSIX mounts. `cygpath -m /your/path` prints the right form.
2. **`~/.wolf-fc/data_dir.txt`** — a single line of plain text containing a folder path. The Windows installer writes this on install; you can also edit it by hand to relocate the data files later, or `echo /path/to/wl6 > ~/.wolf-fc/data_dir.txt` on Linux/macOS if you'd rather not set an env var.
3. **`./data/`** (relative to the current working directory). The dev workflow: drop the files in the project's `data/` directory and `./run.sh` / `make` / `./build/wolf-fc` find them.
4. **`$(PREFIX)/share/wolf-fc/data/`** (compile-time install location). The fallback baked into the binary at build time (the Makefile passes it to `fcc` as `--flag install_data_dir=...`; the DOS build has none). `make install` will copy `./data/*.WL6` here automatically when present; otherwise put them there manually after install.

The startup banner prints `Data dir: <path>` so you can see which layout the running binary picked.

### Installing the FC compiler

If `command -v fcc` works in your shell already, skip this section. Otherwise, clone and install [fc-lang](https://github.com/stephen-swensen/fc-lang):

```bash
git clone https://github.com/stephen-swensen/fc-lang.git
cd fc-lang
make                                    # release build (-O2)
sudo make install                       # installs to /usr/local by default

# ... or for a user-local install (no sudo):
# make install PREFIX=$HOME/.local      # then ensure $HOME/.local/bin is on PATH
```

This puts the `fcc` binary in `$PREFIX/bin/` and the FC stdlib in `$PREFIX/share/fcc/stdlib/`. Wolf-FC's `Makefile` resolves the stdlib path automatically by following `fcc`'s install prefix on `PATH`; override with `FCC_STDLIB=/path/to/stdlib` if you have a non-standard layout. Re-run `make install` from `fc-lang` after pulling compiler updates.

See [`fc-lang/README.md`](https://github.com/stephen-swensen/fc-lang) (or `make help` in that repo) for full compiler-build options, including dev (`-O0`) builds and packaging-style installs (`PREFIX`, `DESTDIR`, `bindir`, `datadir`).

## Build and Run

The project uses a GNU Makefile (the same convention as `fc-lang`):

```bash
make                    # build the binary at ./build/<os>/wolf-fc
./run.sh                # build (if needed) and run
make check              # build (if needed) and run the regression suite
make dev                # clean rebuild at -O0 with debug symbols
./run.sh --native       # build with fcc --native (fast build, unoptimized; Linux x86-64) and run
make installer          # (MSYS2 UCRT64 only) package dist/wolf-fc-setup-<version>.exe via Inno Setup
make help               # list every target and variable
```

Build artifacts land in `./build/<os>/` (e.g. `build/linux/`, `build/windows/`) so a single source tree shared across two OSes — for example WSL Linux and MSYS2 on the same Windows box accessing the WSL filesystem via `\\wsl.localhost\...` — can hold both binaries without one stomping the other. `./run.sh` and `make check` use `make print-bin` to find the right binary for whichever OS they're running on.

For a fast edit-build-run loop on Linux x86-64, `NATIVE=1` (or `make native`, or `./run.sh --native`) builds with fcc's experimental native backend: fcc writes machine code directly and links the executable itself, so a rebuild takes a fraction of a second instead of a full C compile. The code is unoptimized, about as fast as `make dev`. The binary is `build/<os>/wolf-fc-native`, next to the regular build rather than replacing it, and `make check NATIVE=1` runs the regression suite against it.

### Installing system-wide

```bash
sudo make install                   # default PREFIX=/usr/local
make install PREFIX=$HOME/.local    # user-local (no sudo)
make uninstall                      # remove the binary + share/wolf-fc/ tree
```

`make install` copies the binary to `$(PREFIX)/bin/wolf-fc`. If `./data/*.WL6` is present at install time, it's also copied to `$(PREFIX)/share/wolf-fc/data/` — that's the location the installed binary falls back to when run from a directory without `./data/`.

### Options

| Flag | Effect |
|------|--------|
| `--mommy-mode[=MODE]` | Content filter for sensitive players (also on the Options menu, where it persists). `MODE` is `off`, `dogs`, `gore`, or `both`; bare `--mommy-mode` means `both`. **`dogs`** skips spawning every dog enemy. **`gore`** replaces every enemy death animation (dogs included) with a fade-to-invisible on the last live sprite, draws no corpses, stops BJ's HUD face short of the bloodied art, and filters the gore decorations — blood puddles, bones, gib piles, the hanged man, the caged skeleton (which becomes an empty cage so it still blocks) — out of the map. Works in both interactive and `--test` modes; may appear before or after `--test`. |
| `--level=N` | Skip the title / menu and drop straight into map N in playing phase. `N` is `0..59` (six episodes of ten maps). Handy for jumping to a specific boss fight — see table below. |
| `--difficulty=N` | Override the starting difficulty: `0` = Can I play Daddy, `1` = Don't Hurt Me, `2` = Bring 'Em On, `3` = I Am Death Incarnate (default). Combines with `--level`. |
| `--near-boss` | After the level loads, teleport the player to an open tile adjacent to the first boss enemy on the map, facing the boss. No-op on maps without a boss. Combine with `--level=N` to start a specific boss fight immediately. |
| `--near-goldkey` / `--near-silverkey` / `--near-gibs` | Same idea but for the first gold-key / silver-key / gibs pickup on the map. Handy for eyeballing HUD changes and the gibs-at-low-HP branch without playing through. First gibs map is `E1M2` (`--level=1 --near-gibs`). |
| `--cheat` | Pre-activate both Doom-style cheats (`IDDQD` god mode + `IDKFA` all-keys / all-weapons / full non-depleting ammo / locked score) from the very first frame. The gifts re-apply on every death while the IDKFA latch stays on. |
| `--max-scale=N` | Cap the auto-picked supersample factor at N (default 6, floor 2). Lower for older CPUs that stutter at the auto-pick; raise on high-end machines where 4K+ panels could put more rays to good use. See [Display pipeline](#display-pipeline) below. |
| `--debug` | Start with the debug overlay on (also toggleable in-game with **TAB + D**). Draws a small top-right readout: **FPS** + per-frame *work* vs. the vsync budget (`work/budget ms`, red while work overruns the budget or just after a dropped frame); a cumulative **drops** count of genuinely missed vblanks plus **jit**, the EMA sub-frame timing wobble in ms (scheduler / compositor wake latency — healthy variance, not lost frames), both measured with the high-res timer so they catch stutter the millisecond clock can't; and the active framebuffer / screen resolution + AA mode. Drawn straight to the display, so it never lands in screenshots. |

### Jump-to-boss cheat sheet

Each episode ends on map 8 (map 9 is the secret level). Add `--near-boss` to also teleport directly in front of the boss instead of landing at the map's designed spawn point:

| Boss | Episode | Map (0-indexed) | CLI |
|------|---------|-----------------|-----|
| Hans Grosse | E1 | 8 | `./run.sh --level=8 --near-boss` |
| Dr. Schabbs | E2 | 18 | `./run.sh --level=18 --near-boss` |
| Adolf Hitler | E3 | 28 | `./run.sh --level=28 --near-boss` |
| Otto Giftmacher | E4 | 38 | `./run.sh --level=38 --near-boss` |
| Gretel Grosse | E5 | 48 | `./run.sh --level=48 --near-boss` |
| General Fettgesicht | E6 | 58 | `./run.sh --level=58 --near-boss` |

The same functionality is available from the main menu: **NEW GAME → Episode → Map → BOSS FIGHT** picks map 9 of the chosen episode and teleports you next to the boss. Picking a regular map (1–10) starts at the map's designed spawn.

## Controls

Classic Wolfenstein 3D controls:

| Key | Action |
|-----|--------|
| Up / Down arrows | Move forward / backward |
| Left / Right arrows | Turn left / right |
| Alt + Left/Right | Strafe left / right |
| Left Shift | Run (2x speed) |
| Left Ctrl | Fire weapon |
| Space | Use: open or close doors / activate elevator (from its east or west face, as in the original) / push wall |
| 1 – 4 | Select weapon (knife / pistol / machine gun / chain gun) |
| S | Save screenshot to `~/.wolf-fc/screenshots/ss_NNN.png` |
| F11 or Alt + Enter | Toggle fullscreen |
| Escape | Open the menu (pauses gameplay). QUIT lives on the menu; Esc backs out of submenus |

Two original-game rules worth knowing because they read as bugs if you don't expect them: items are collected the way the original's sprite pass does it — from the tile just ahead of you as you walk up, never one you're standing on or have beside you — and actors keep a one-tile stand-off from you (you can't close to within a tile of them either), so melee kills happen at arm's length.

### Secret cheat codes

As in the original, two chord cheats work during gameplay — hold all three keys at once:

| Chord | Effect |
|-------|--------|
| M + L + I | Refill: 100 health, 99 ammo, both keys, chaingun; score zeroed |
| B + A + T | Flavor message only (no gameplay effect) |

There are also two Doom-style sequence cheats (type the letters in order, no need to hold):

| Sequence | Effect |
|----------|--------|
| I D D Q D | Toggle god mode (silently absorbs all damage; refills health on activation). Status bar grows a yellow outline while active. |
| I D K F A | Toggle "all keys, full arsenal": grants both keys, chain gun, 99 ammo on activation, and latches non-depleting ammo + locked score until toggled off |

And the original game's TAB-held cheats (hold TAB, press another key). The original gated these behind its `goobers` command-line parameter (the `-debugmode` switch is Spear of Destiny's); we leave them always available:

| Combo | Effect |
|-------|--------|
| TAB + G | Toggle god mode (same flag as IDDQD, plain "God mode" banner) |
| TAB + I | Free items: heal to 100, +50 ammo (cap 99), bump weapon one tier, +100 000 score |
| TAB + N | Toggle no-clip (walk through walls, doors, enemies, static decorations) |
| TAB + E | End level (skip straight to the intermission screen; on a boss floor this pays the flat bonus and drops you on the secret floor, as the original's cheat does) |
| TAB + H | Hurt self for 16 damage |
| TAB + D | Toggle the debug overlay (FPS / work-vs-budget / drops + jitter / resolution). Works in any phase. See `--debug` above. |

> **Note:** On Windows, rapid Ctrl presses trigger the Sticky Keys accessibility popup. If this gets in your way during combat, turn off Sticky Keys in Settings → Accessibility → Keyboard.

## Headless Test Mode

The binary supports a `--test` flag that runs the game engine without opening a window or audio device. Commands are passed as additional arguments and executed left-to-right; each tick-advancing command simulates one frame at a fixed `dt = 1/35s`. This enables scripted, reproducible "play" from the shell — useful for regression testing, verifying gameplay logic, or generating screenshots from specific positions.

### Usage

```bash
./run.sh --test <command> [<command> ...]
```

Or run the built binary directly after a normal `./run.sh` to avoid rebuilding:

```bash
/tmp/wolf-fc-bin --test fwd:20 turnr:90 space wait:30 ss:out.png state
```

Since `run.sh` rebuilds on every invocation, invoking the pre-built binary directly is faster for iterative testing.

### Commands

| Command | Effect |
|---------|--------|
| `fwd:N` | Hold forward for N ticks (≈ N/35 seconds) |
| `back:N` | Hold backward for N ticks |
| `turnl:N` / `turnr:N` | Turn left / right by N degrees (instant) |
| `run` | Toggle the shift/run modifier |
| `space` | Press space once (open or close a door, elevator, push wall) |
| `wait:N` | Advance N ticks with no input (for door/push-wall animation) |
| `ss:FILE` | Render current frame and save as PNG to `FILE` (with game-state metadata in a `tEXt` chunk) |
| `state` | Print position, direction, health, ammo, score, lives, level, keys, and `flash` (the damage-flash counter in tics) |
| `goto:X,Y` | Teleport player to tile center `(X+0.5, Y+0.5)`. Items are collected the original way — from the tile ahead of you, facing it — so to pick one up teleport next to it, face it, and `wait:1` |
| `sethp:N` | Set health to N (debug) |
| `hurt:N` | Take N points of damage through the real damage path (difficulty quartering, god mode, the flash counter, death). Not a tick. |
| `setammo:N` | Set ammo count to N (debug) |
| `setweapon:N` | Select weapon slot 0-3 (knife/pistol/MG/chain) |
| `fire` | Press fire for one tick, starting an attack cycle; the shot itself (hitscan, ammo, weapon SFX) lands 12 tics later — on the 6th tick counting the press — so follow it with `wait:5` before inspecting the target |
| `givekeys` | Grant gold and silver keys (debug) |
| `mli` | Fire the M+L+I cheat effect (refill + chaingun + score reset) |
| `bat` | Fire the B+A+T flavor-message cheat |
| `iddqd` | Toggle Doom-style god mode (also refills health on activation) |
| `idkfa` | Toggle Doom-style "all keys, full arsenal" cheat: both keys, chain gun + 99 ammo on activation, and latched non-depleting ammo + locked score until toggled off |
| `psyched` | Force the "GET PSYCHED!" full-screen load overlay timer (debug — bypasses the test-mode gate so `ss:` can capture it) |
| `gotgatling` | Force the GOTGATLINGPIC face-cell swap timer (debug — paints over the BJ face slot in render_hud for the duration) |
| `facetile` | Print the tile the player is facing and the `next_level` flag (debug) |
| `probe` | Movement diagnostic: dump the player's bbox tiles, any wall/door blocking each, and every live enemy within 2 tiles (distance + tile). First stop for "player can't move here" reports. |
| `enemies` | Print totals per enemy kind and per state |
| `enemylist` | Print each enemy: index, tile, kind, state, direction, hp, area number, `vis` (1 = on screen this tick, the sight-falloff flag), `act` (1 = has ever been on screen; a 0 actor in a room not connected to the player's by open doors doesn't think at all) |
| `projectiles` | Dump every live enemy projectile: index, kind (needle/rocket/fire/boom/smoke), position, travel angle, animation frame, and `rot` — the rocket's eight-way view as seen from the player (0 = nose-on, relative to the view it would show from directly behind) |
| `killenemy:N` | Overkill enemy at index N via `damage_enemy` (drops, score, kill counter all fire as if shot) |
| `hold_fire:N` | Hold the fire key for N ticks (one press; the machine gun / chain gun keep cycling while held, pistol / knife fire once). A shot lands 12 tics (6 ticks) after the press. |
| `setfire:0\|1` | Latch the fire key down (1) or up (0) without advancing time, so a following `fwd:` / `turn*:` / `wait:` runs with the trigger held — the "walk and shoot" case `fire` (one tick) and `hold_fire:` (stationary) can't reproduce. Not a tick. |
| `hurtenemy:N,DMG` | Apply DMG damage to enemy N through the same path as a bullet: sneak-attack doubling, noise flag, wake-up + alert vocal, pain flinch. Not a tick. |
| `kill` | Instant-kill the player; transitions straight to the dying phase. Leaves `killer_active` false, so the death-cam swing is a no-op. |
| `killby:X,Y` | Like `kill`, but latches `(X, Y)` as the killer's world position so the dying-phase camera swing has a target to rotate toward. |
| `arrows` | Print every plane-1 ICONARROWS path-marker tile (`x,y` and dir 0..7) |
| `mapdump` | ASCII plan of the current map, one row per line: `#` wall, `D` door, `.` floor, `@` player, `F` Fake Hitler, `B` any other boss, `e` other live enemy, `x` corpse. Handy for seeing which side a scripted approach reaches an actor from (a north-facing boss is blind to anyone south of him). |
| `exittiles` | Print every plane-1 EXITTILE marker (`x,y`) on the current map — boss-map exits that fire the BJ-victory cutscene when stepped on |
| `pickups` | Print every live pickup sprite on the current map (`[idx] (tx,ty) kind=<name>`), filtering out static decorations. Enemy drops show up after the corpse lands. |
| `statics` | Print the static-sprite census for the current map: total live decorations, how many of them block, and how many are gore sprites (`gore=0` is what Mommy Mode's gore arm guarantees) |
| `setlevel:N` | Load level N (0..59) and enter gp_playing. Clears the pending level-transition latches, so it is safe to use straight after `endepisode`. |
| `setepisode:N` | Jump to the start of episode N (0..5) — level=N*10 |
| `setdifficulty:N` | Re-apply difficulty N (0..3) to the current level, re-running spawn filtering |
| `setphase:X` | Force phase: `title` / `menu` / `epmenu` / `diffmenu` / `savemenu` / `loadmenu` / `playing` / `viewscores` (View Scores entry into the high-scores screen) |
| `hs_qualify:S,L,E` | Drive the high-scores entry path with a synthetic `(score, level, episode)` triple — same as a real death routing through CheckHighScore. |
| `hs_name:STR` | Type a name into the high-scores edit buffer (only meaningful while the screen is in edit mode). Followed by `advance` to commit. |
| `hs_state` | Dump every row of the high-scores table + the current edit state. |
| `music` | Print the AUDIOT chunk that should be playing for the current phase (no audio device required) |
| `endepisode` | Start the BJ victory run from where the player stands, as a real boss exit does (quick path to the episode-end screens) |
| `tabe` | The TAB+E cheat: end the level by the elevator path on any floor, boss floors included (bonus-floor tally, then the secret floor) |
| `advance` | Simulate the ack-key press on intermission / episode-end / victory / game-over (intermission accepts any key in interactive mode) |
| `save:N` | Write the running world to save slot N (0..9) under `~/.wolf-fc/saves/` |
| `load:N` | Read save slot N back into the world (level reloaded, state overlaid) |
| `listsaves` | Dump each save slot (`slot N: E<ep>M<lvl> diff=... score=... label=...` or `EMPTY`) |
| `counters` | Print kills/secrets/treasures counters + par time + phase |
| `level_stats` | Print the totals `level.build` counted for the current map (enemies / pushwalls / treasures) |
| `epstats` | Print the per-episode running totals + the averages the episode-end victory screen derives from them |
| `phase` | Print current phase + timer + lives + `active` (has_active_game — whether the main menu offers BACK TO GAME / SAVE GAME) |
| `prefs` | Dump the current persistent preferences (music/SFX/digi on-off, per-source gains, mommy-mode `0`=off / `1`=dogs / `2`=gore / `3`=both, shadow-depth, BJ/enemy speed %, automap) |
| `setscale:N` | Force the supersample factor to N (2..8), reallocating dbuf/zbuf/ssaa buffers. Combine with `bench:` to measure render-pipeline cost at a specific upscale level. |
| `setssaa:N` | Force the Anti-Alias mode: `0` = off, `1` = vertical-only 2×, `2` = full 2×2. Test mode defaults to off for bit-stable screenshots; combine with `bench:` / `benchparts:` to profile the supersampled raycaster + downsample paths. |
| `bench:N` | Render N full frames at the current scale and report total / per-frame / fps. Set position+state first with the usual `fwd:`/`goto:`/`setlevel:` commands. |
| `benchparts:N` | Per-section render profile (raycaster, billboards, weapon, SSAA downsample, HUD, composites) over N iterations. Useful for spotting which pipeline stage dominates at a given scale. |
| `audiobench:N` | Render N seconds of WONDERIN through the OPL2 music chip and report total / per-sample / realtime-multiplier. Used to compare OPL2 emulator performance across implementations. |
| `digi_slots` | Dump the 4-voice digi-mixer slot table (per-slot `playing` + `sound_num` + active count). Verifies the retrigger-dedup policy. |
| `dcsprite` | Dump the death-cam sprite layout (`dx/dy/dw/dh` in dbuf-cell units) that `death_cam.render_sprite` would use — guards against the fb-vs-dbuf coordinate mixup. |
| `endartnext` / `endartexit` / `endart_state` | Endart-article testing: step forward one page / simulate Esc back to the menu / print the current page and total page count. |
| `vginfo:N` | Print the decoded width/height/offset of VGAGRAPH chunk N (verifies the Huffman decoder). |
| `vgrender:CHUNK,FILE.png` | Render one VGAGRAPH pic to the framebuffer, top-left aligned, and save it as a PNG. |
| `vgrenderfont:FILE.png` | Render the whole font ASCII range (32–126) to the framebuffer and save it, for verifying glyph extraction. |
| `vgtable` | Dump the VGAGRAPH picture-dimensions table (every pic chunk → `WxH`). |

### Examples

Walk forward, open a door, walk through:

```bash
./wolf-fc-bin --test fwd:15 space wait:40 fwd:20 state
```

Verify an item pickup (player starts at 100 HP; food only picks up below max):

```bash
./wolf-fc-bin --test sethp:50 goto:29,51 state
# → health=60 (food gave +10)
```

Exercise the elevator switch on E1M1:

```bash
./wolf-fc-bin --test goto:25,47 turnl:90 space facetile
# → facing=(25,46) tile=21 next_level=1
```

Capture a screenshot of an opened door:

```bash
./wolf-fc-bin --test fwd:15 space wait:40 ss:door.png
```

### Output streams

Normal output (`state`, `facetile`, `ss:` confirmations, load progress) goes to **stdout**. Bad-argument warnings (e.g. `bad arg 'fwd:oops': expected integer tick count`) go to **stderr** so they don't contaminate stdout-based diffs. Use `2>&1` if you want them merged when debugging.

### Verifying screenshots

Screenshots are PNG files (8-bit RGB, 320×200, uncompressed-deflate) with an optional `tEXt` chunk containing current game state (position, direction, health, ammo, score, level, etc.) as key/value lines. Standard tools open them directly, and the metadata is readable with any PNG inspector — `python3 -c 'import struct,zlib; …'` works with stdlib only.

### Regression tests

A scripted test suite lives in [`tests/run-tests.sh`](tests/run-tests.sh) and exercises spawn tables, pickups, doors, hitscan combat, enemy AI, and the movement edge cases that have previously regressed (door straddle, mutual deadlock with a chasing enemy).

```bash
./tests/run-tests.sh          # run everything
./tests/run-tests.sh -k door  # only tests whose name contains 'door'
./tests/run-tests.sh -v       # print each test's output even on success
```

The tests rely on the enemy RNG's fixed seed for reproducibility — scripted scenarios reproduce bit-identically, so assertions on exact HP/score/position values are safe. When AI changes shift the RNG-call order, expected values will need updating; the failures are loud rather than silent.

## Architecture

All project `.fc` sources live in `src/`. All project modules are declared at the top level (no namespaces), so they're reachable from any file by qualified name without imports. The source tree is split by subsystem:

**Engine core**

- **`main.fc`** — Entry point, and nothing but: program-wide constants, CLI parsing, asset loading, `world` assembly, SDL window / renderer / audio-device wiring, and the interactive game-loop skeleton. No file-scope mutable state anywhere in the project: buffers, caches, counters, and launch-time config all hang off one of the context structs.
- **`world.fc`** — The cross-cutting game vocabulary: the `game_phase` state machine, the `game` and `world` state structs (the `world` god-handle groups `{g, lv, lv_data, rc, ac, sm, hs, vg, font}`), episode structure + per-episode stat accounting, and the score / extra-life rules.
- **`flow.fc`** — The orchestrators every path funnels through: `flow.tick(w, dt)` (per-frame simulation), `flow.render_frame(w, vs, pal)` (per-frame rendering), phase-transition routing (level-end, episode-end, death, restart), and screenshot capture.
- **`player.fc`** — Player movement, collision against tilemap + doors + enemies, camera plane update, weapon firing, and the IDDQD / IDKFA / TAB-debug cheats. Owns the per-life / new-game / input-clear reset helpers and movement tuning constants.
- **`level.fc`** — Per-level geometry and lifecycle: the `level` struct with its build / destroy / reload module, tilemap decode, area-flood reachability, spawn filtering by difficulty, animated doors, push-walls, pickup collection.
- **`combat.fc`** — Enemy data tables, finite-state AI, projectile simulation, and the player-fired hitscan path.
- **`testmode.fc`** — The `--test` command interpreter (`testmode.run_cmd`) behind the headless scripted-play mode.

**Rendering and UI**

- **`render.fc`** — The `render_ctx` framebuffer struct, DDA wall raycaster, billboard sort + draw, the opt-in top-left automap overlay (Options → Map; a wolf-fc divergence — the original has none), and the viewport-overlay pipeline (damage flash, elevator fade, dying-phase stipple, supersample upscaler, optional 2× SSAA box-downsample, PNG screenshot encode). See [Display pipeline](#display-pipeline).
- **`video.fc`** — Display geometry management: framebuffer width from display aspect (Hor+ widescreen), supersample-factor pick from drawable size, `render_ctx` allocation / resize, SSAA buffer rebinding, and SDL texture rebuild — the machinery behind the Change View menu and window-resize handling.
- **`ui.fc`** — UI primitives shared by every non-3D phase: music track IDs + the per-level `songs[]` table, the cached VGAGRAPH pic blitter, font, and the status-bar HUD with BJ-face animation.
- **`menu.fc`** — Main menu and submenus (episode, difficulty, map, save / load slot list, change-view), plus the quit-confirmation prompt pool.
- **`cutscenes.fc`** — Per-phase state machines and renderers for the title screen, parental-advisory splash, intermission scoring, BJ victory, death-cam, episode-end art screen (the `^P`/`^E`/`^C`/... markup parser lives here), and the high-scores screen with inline name editor.

**Audio**

- **`sound.fc`** — Format drivers (`imf` music, `adlib` SFX, `digi` PCM) and the additive `mixer` that consumes them. See [Audio pipeline](#audio-pipeline).
- **`sfx.fc`** — The `audio_ctx` handle, sound-effect trigger helpers, the 76 sound-ID enum, the `digi_slot[]` / `adlib_chunk[]` lookup tables that pick the right delivery path per ID, and the audio-thread side of the pipeline (the SDL audio callback + lock-free command-ring consumer).
- **`opl2.fc`** — Standalone YM3812 FM synth emulator: chip state, register writes, sample generation, AdLib instrument helpers, and the shared `fill_ticked` driver runner. Not wolf-specific.

**I/O and host**

- **`data.fc`** — Wolf3D asset loading: `bytes` (little-endian readers), `palette` (256-entry VGA), `vswap` (wall textures, sprites, PCM), `maps` (Carmack + RLEW map decompression), `vgagraph` (Huffman-coded UI graphics), `audio` (AUDIOHED / AUDIOT chunk index).
- **`save.fc`** — Save / load slots and the on-disk encoding, `~/.wolf-fc/config` persistence (music / SFX / digi toggles, per-source gain percentages, mommy-mode, shadow-depth, view-mode, scale-factor, Anti-Alias mode, BJ / enemy speeds, automap toggle), and a leaf `paths` module that resolves `~/.wolf-fc/` directory locations.
- **`input.fc`** — The SDL event pump and every per-phase key binding: menu navigation, the save-name and high-score inline editors, gameplay keys, cheats, fullscreen toggle, and window-resize handling.
- **`sdl2.fc`** — Flat `extern` FFI against `SDL2/SDL.h`: lifecycle, window (incl. fullscreen-desktop + high-DPI), the accelerated 2D renderer (used only as a blit primitive for one streaming ARGB8888 texture), keyboard events, and the audio device.
- **`png.fc`** — Pure-FC PNG writer (CRC-32, Adler-32, stored deflate, optional tEXt metadata) used by the screenshot path.

SDL2's role is deliberately minimal — it's a host abstraction, not a rendering framework. Each frame, the engine draws into a `u32[]` ARGB framebuffer entirely in FC, then uploads it as a single streaming texture via `SDL_UpdateTexture` + `SDL_RenderCopy` + `SDL_RenderPresent`; the scale-quality hint is pinned to `nearest` for crisp upscaling. The 2D renderer is never asked to draw geometry — no `SDL_RenderFillRect`, no per-sprite textures, no shaders. Audio is equally bare: SDL drives a single `SDL_AudioCallback` that our own mixer fills with raw S16 PCM (no `SDL_mixer`). Input is keyboard-only, driven by `SDL_PollEvent` against `SDL_KEYDOWN`/`SDL_KEYUP`. No `SDL_image`, `SDL_ttf`, `SDL_mixer`, or `SDL_net` — just core `SDL2`, linked dynamically.

### Display pipeline

Wolf-fc renders one ARGB frame per tick entirely in FC, then hands it to SDL2 as a single streaming texture. Up to three CPU buffers do the work:

- **`fb`** (`fb_w × 200`) — logical framebuffer for the HUD, menus, fonts, and low-resolution viewport overlays (banner messages, GET PSYCHED!). Stable layout — UI code never has to know about supersampling.
- **`dbuf`** (`screen_w × screen_h`, where `screen_w = scale × fb_w` and `screen_h = scale × 200`) — the supersampled buffer that walks out to SDL.
- **`ssaa_buf`** (viewport only) — allocated only when Anti-Alias is on. Two on-modes size it differently: **Vert 2x** is `screen_w × 2 × view_render_h` (2× vertical density only); **Full 2x** is `2 × screen_w × 2 × view_render_h` (2× on both axes). The 3D viewport renders here and is box-filter downsampled into the viewport region of `dbuf` before any tint / dissolve runs. HUD is not antialiased (it's bitmap pixel art).

3D phases (playing / dying / bj_victory / death_cam) write the viewport through a `vbuf` slice that aliases either `dbuf`'s top rows (SSAA off, raycaster writes straight through) or `ssaa_buf` (SSAA on, downsample into `dbuf` afterward). HUD work funnels through `fb`. Two compositor passes merge them at the end of the frame:

```
   raycaster.render_walls       ─┐
   billboards.render             ├─  high-res writes              vbuf
   player.render_weapon          │     (vbuf_w × vbuf_h)
                                ─┘
                                  ↓ overlay.ssaa_downsample (no-op if SSAA off)
   overlay.viewport_tint        ─── viewport-region writes       dbuf
                                                                  (screen_w × screen_h)
                                                                  fb
   hud.render                   ─┐                                (fb_w × 200)
   hud.render_message            ├─  logical-resolution writes
   pics.render_get_psyched      ─┘
                                  ↓ overlay.composite_view_overlay
                                  ↓ overlay.composite_hud
                                  ↓ SDL_UpdateTexture (one ARGB texture)
   logical surface                screen_w × (screen_h × 1.2)      VGA pixel aspect
                                  ↓ SDL letterbox into drawable
   drawable                       out_w × out_h                    real panel pixels
```

Non-3D phases (title / main menu / intermission / endart / high scores) skip the dbuf intermediate: everything draws into `fb`, then `overlay.upscale_nx` paints the whole thing into `dbuf` in one pass.

**Hor+ widescreen.** `fb_w` is dynamic and the horizontal FOV scales with it (Hor+: same vertical FOV, more peripheral world; wall verticals stay perspective-correct). UI elements stay anchored in a 320-wide region centred inside the wider framebuffer.

**Three pickers in Main Menu → Change View** drive the geometry, with a five-line footer that prints the live numbers for every stage so you can see exactly how the choices map down to your monitor:

- **Aspect Ratio** — `Auto` queries the SDL display, computes `fb_w = round(320 × display_aspect / (4/3))`, and clamps to `[320, 640]` (even values only). Any aspect ratio works — ultrawide, vertical, exotic — not just the named presets. `Original (4:3)` pins `fb_w = 320`. `Widescreen (16:10)` pins 384. `Widescreen (16:9)` pins 428.
- **Scale Factor** — `Auto` picks the largest integer in `[2 .. max_scale]` (default `max_scale = 6`, override with `--max-scale=N`) that fits inside the actual pixel drawable in both axes after the 1.2× VGA-aspect stretch, so the texture matches the panel as closely as possible before SDL's downstream stretch. Or pin to a specific `2x .. 12x` if you want deterministic behaviour regardless of window size.
- **Anti-Alias** — `Off` by default, with two on-modes. **Vert 2x** renders the 3D viewport at 2× vertical density (`screen_w × 2 × view_render_h`); **Full 2x** renders at 2× on both axes (`2 × screen_w × 2 × view_render_h`), on top of the Scale Factor. Either mode box-filter downsamples into `dbuf`. Independent of `max_scale` — the 2× factor stacks regardless, so Scale 6 + Full 2x is a 12× internal raycast. Smooths wall-edge stairsteps, sprite silhouettes, and texture-banding diagonals; doesn't touch the HUD. Full 2x costs roughly 4× the raycaster work plus one downsample pass; Vert 2x is the cheaper middle ground (~2×).

All three choices persist in `~/.wolf-fc/config` and apply on the fly without a restart. The auto pick re-runs on cross-monitor moves between different-DPI displays (Windows per-monitor v2) and on aspect-ratio changes (the binding axis differs at fb_w=320 vs 384 vs 428 against the same drawable).

The raycaster casts `vbuf_w` rays per frame (= `screen_w` with AA off, `2 × screen_w` with AA on), so a 16:10 panel at 1920×1200 in Auto sees ~5× the ray density of a fixed 320-column reference — more sample points per wall column means visibly less near-vertical edge stairstep and far-distance texture shimmer. Flipping AA on doubles that ray density again and lets the downsample average wall-edge transitions across neighbouring rays.

Reference points at native pixel resolutions in **Auto** (the aspect picker matches `fb_w` to the panel, so SDL's downstream stretch is minimal):

| Drawable    | Auto fb_w  | scale     | Texture     | Notes |
|-------------|------------|-----------|-------------|-------|
| 1280 × 720  | 428 (16:9) | 2         |  856 × 400  | small panel — supersampling capped by horizontal pixels |
| 1920 × 1080 | 428 (16:9) | 4         | 1712 × 800  | clean 16:9 fit |
| 1920 × 1200 | 384 (16:10)| 5         | 1920 × 1000 | perfect 1:1 to drawable |
| 2560 × 1440 | 428 (16:9) | 5         | 2140 × 1000 | horizontally bound |
| 3840 × 2160 | 428 (16:9) | 6 (clamp) | 2568 × 1200 | natural pick is 8; `--max-scale=8` to unlock |

**Render-side optimizations.** At supersample factor `N` the raycaster casts `N×` as many rays and writes `N²×` as many viewport pixels as a fixed-320 reference, so the 3D viewport is the hot path by a wide margin. Several layers of work conspire to keep it cheap:

- **DDA wall raycaster.** One ray per `vbuf` column. Door midplane test, push-wall ray-vs-AABB intersection, side-face dimming (Y-faces shaded 25% darker) are all folded into the per-column setup.
- **Tile-rasterized 16-column blocks.** Columns are processed in groups of 16 (one cache line of dwords on x86_64). Phase 1 runs the per-column DDA + texture setup for all 16 columns and stashes per-column state in stack-local arrays. Phase 2 walks the y-range and writes 16 adjacent dbuf positions per row, so per-pixel store traffic collapses from one cache line per write to one cache line per 16 writes.
- **Fast / edge band split.** Phase 2 partitions each block into three y-bands. The fast band runs only when every column in the block is active — the inner k-loop has zero per-pixel skip / range branches and gcc unrolls it cleanly. Edge bands above and below keep the full per-pixel tests for partial-coverage rows.
- **Pre-shaded column LUT.** Each column pre-shades all 64 source rows into a stack-local 64-entry LUT before the per-pixel loop, so the inner loop is a single `dbuf[…] = lut[tex_y]` table lookup — no shade math, no palette indirection, no `vs.raw` bounds check per pixel.
- **Pre-shaded `pal_dim`.** With distance shading off (the OG-faithful default), `shade` is exactly `1.0` (X-faces) or `0.75` (Y-faces) per column. We precompute `pal_dim = pal × 0.75` once per frame and the LUT setup picks the right palette directly, skipping ~64 `shade_color` calls per column. Distance shading on (Options → Shadow Depth > 0) keeps the original per-pixel path.
- **Sprite z-buffer.** The wall pass populates a `vbuf_w`-wide z-buffer of perpendicular distances; billboard sprites column-test against it so they clip correctly behind walls without per-pixel z work.
- **SWAR SSAA downsample.** The 2× box filter uses nested byte-parallel rounding-average ops (`avg2(a,b) = (a|b) - (((a^b)>>1) & 0x7F7F7F7F)`) across all four ARGB lanes in 6 ALU ops per output pixel — no per-channel mask / shift / add fan-out. Same kernel x86 PAVGB and ARM URHADD implement in hardware; bias vs. exact mean is up to +1/255 per channel, well below visible threshold.
- **Pic cache.** `pics.draw` lazily decodes each VGAGRAPH chunk into ARGB once and caches the result, so HUD / menu / intermission frames after the first are flat memcpys.
- **Pre-decoded title backdrop.** `TITLEPIC` is decoded once at startup and every menu frame just copies it.
- **Conditional backbuffer clear.** SDL's letterbox / pillarbox bars only need to be drawn when the logical surface doesn't fully tile the drawable; the per-frame `SDL_RenderClear` is skipped otherwise (~33 MB/frame saved at 4K).
- **Frame-skip on static phases + HUD.** `dbuf` is persistent across frames, so pixels that are unchanged from the previous frame don't need to be repainted. The main loop renders every other iteration on static phases (`pg13`, `title`, `main_menu`, `intermission`, `episode_end`, `endart`, `high_scores`) — any keydown forces a full render, so menu navigation and name entry stay crisp. During gameplay, `hud.render` + `composite_hud` are skipped on alternate frames; the 3D viewport (raycaster, billboards, weapon, tints) still renders at full rate, but the HUD strip in `dbuf` is reused from the prior frame — effectively a 35 Hz HUD on top of a 70 Hz viewport. Skipped frames still call `SDL_RenderPresent` so vsync timing and audio queue cadence are preserved. Measured ~50% CPU reduction on title-screen idle.

**Platform notes.** On native Windows, wolf-fc declares per-monitor v2 DPI awareness so the renderer reports real pixels (not OS-DPI-scaled coordinates). On Linux/X11 with fractional-scaling compositors (Cinnamon, GNOME), the X canvas is what SDL sees — typically a render-larger-then-downscale arrangement (e.g. 1920×1080 panel @ 150% reports as 2560×1440), and the compositor applies a final downscale invisible to clients. That free-supersampling path costs CPU but yields a smoother panel image; cap with `--max-scale` if it's too expensive. WSLg's XWayland reports its own client-area size and ignores Windows DPI hints — there's no SDL2 path that surfaces real-pixel resolution from inside a WSLg client.

**Frame pacing.** The simulation is variable-`dt` — `tick(w, dt)` advances everything by the real elapsed time — and under vsync the display cadence is rock-steady, but the *measured* `dt` is not. It comes from millisecond-resolution `SDL_GetTicks`, so a true 16.667 ms frame reads as 16 or 17, and scheduler / compositor wake jitter nudges it a little further. Feeding that noisy `dt` straight into `position += velocity · dt` makes each displayed frame advance the world by a slightly different amount even though the frames are shown at a constant rate — sub-pixel motion judder, most visible on a slow pan along a wall. So the loop snaps `dt` to the nearest whole multiple of the display's refresh interval (`refresh_interval_ms`, read from the active display mode at startup, re-derived on cross-monitor moves, and printed in the `Display: … Hz` banner) — but only when the frame already landed within 20 % of a clean multiple. A steady frame → exactly one interval; a genuinely dropped frame (~2× interval) → a clean 2× catch-up step; a frame that's nowhere near a multiple (vsync not honored, free-running on battery) → left raw, since rounding it would run the sim fast or slow. The snap disables itself when the refresh rate is unknown, and never runs in `--test` mode (which uses a fixed `dt = 1/35` and bypasses the loop), so the regression suite stays bit-stable.

This is deliberately the *whole* of the frame-pacing story. Because the snap locks one displayed frame to exactly one correctly-sized sim step, motion is already as smooth as the display allows — there is nothing left to interpolate *between*. The textbook "mature" extension — a fixed-timestep accumulator with render interpolation — is intentionally **not** built here: in a variable-`dt` engine it would only buy determinism across refresh rates (not a project goal) while adding up to one sim-step of input latency. Genuine dropped frames (work over budget) are the only residual judder, and no pacing trick can display a frame that was never rendered; the snap just makes the catch-up clean. On a fast machine comfortably within budget the artifact the snap removes is small (~±1 ms of `dt` wobble, often below the perception threshold) — its real payoff is on marginal or busy systems.

### Audio pipeline

Wolf-fc mixes audio entirely in FC, on demand, from SDL2's audio callback. SDL runs `audio_callback` on its own dedicated audio thread and asks it to fill the device buffer — **signed 16-bit interleaved stereo at the device's native rate** (queried from the default output device at startup, 48 kHz on most modern systems and the fallback when detection fails), 1024 frames (~21.3 ms at 48 kHz) by default — whenever the hardware needs more samples; `mixer.fill_frame` produces those samples straight into SDL's `stream`. No `SDL_mixer`, and crucially no push model: running on SDL's thread fully decouples sound from rendering, so even a heavy supersampling / SSAA frame that blows past its budget can't stutter the audio. The render loop never generates samples — it only *mutates* shared audio state (trigger an SFX, swap the music track), under `SDL_LockAudioDevice` so the callback never reads the OPL2 chips or digi slots mid-write, then releases the lock before the slow 3D pass so the callback keeps pulling throughout.

Three format drivers in [`sound.fc`](sound.fc), each consuming bytes from a Wolf3D audio chunk and mixing additively into a shared `i32` buffer:

- **`imf`** (music) — id Music Format. A flat sequence of `(reg, val, delay)` events written to a YM3812 OPL2 chip at a 700 Hz tick rate. Loops the track at end-of-stream. Has a `volume` knob for level-end fade-out. Owns a dedicated chip so its register state never collides with SFX.
- **`adlib`** (SFX fallback) — id-Software AdLibSound chunks. A 23-byte header (length, priority, 16-byte instrument, block) followed by one F-number byte per 140 Hz tick. One voice on channel 0. Owns a separate OPL2 chip so SFX never disrupts the music chip. Used as the fallback for sounds that have no digitized version.
- **`digi`** (PCM SFX, preferred) — 8-bit unsigned PCM straight from the trailing pages of `VSWAP.WL6`, recorded at 7042 Hz, nearest-neighbor resampled to the device rate. Up to 4 simultaneous slots (matches the original Sound Blaster mixing). No chip involved.

Each `sfx.id` constant has both a `digi_slot[id]` and an `adlib_chunk[id]`; `sfx.trigger` prefers digi, falls through to AdLib if no digi exists for that ID. The two SFX paths use different chips, so a fast retrigger of an AdLib effect cleanly preempts itself without ever touching the music chip.

```
   audio_callback(stream, len)                  on SDL's audio thread; frames = len/4
   mix_buf := 0                                 i32, frames × 2   (~21.3 ms @ 1024)
       ↓ imf.fill           music chip → mono, duplicated L = R
       ↓ adlib.fill         SFX chip   → mono, duplicated L = R
       ↓ digi.fill          4 slots    → per-slot pan → L, R independently
       ↓ mixer.soft_clip_to_i16    → i16, written straight into ...
   stream  (SDL device buffer)                  device rate, S16 stereo
```

`mix_buf` is `i32` so the three additive fills can sum freely without per-stage clipping starving later stages of headroom (digi, last in line, was the biggest loser before we widened the intermediate). The final soft-clip is a rational asymptotic curve — linear up to ±24000, then `y = knee + over × range / (range + over)` toward an asymptote at ±32767 — so a single source peak gets ~1.5 dB of compression and three sources peaking together still don't hard-clip. Mirrors how Sound Blaster hardware summed FM and PCM in the analog domain.

**Ticked event-driven generation.** The OPL2 chip in [`opl2.fc`](opl2.fc) runs at the output sample rate. Both `imf` and `adlib` route their per-sample work through one shared helper, `opl2.fill_ticked`, that advances a `tick_accum` counter every emitted sample and invokes the driver's `advance` closure once per event tick:

```
samples_per_tick = sample_rate / tick_rate       (fractional, accumulated)
                 = 48000 / 700  ≈  68.57   IMF music
                 = 48000 / 140  ≈ 342.86   AdLib SFX
```

(The rate is the detected device rate, so `samples_per_tick` is generally fractional — `tick_accum` carries the remainder across samples.) So one chip sample → push to buf → maybe advance one event. The same loop body works at any chip / tick-rate combination, which is why both drivers reuse it unmodified.

**OPL2 emulator.** [`opl2.fc`](opl2.fc) is a from-scratch YM3812 emulator: 18 operators, 9 channels, 4 waveforms, ADSR envelopes, KSL/KSR, feedback FM, soft tremolo / vibrato. The pieces that audibly differentiate OPL2 from a generic FM synth — log-domain envelopes (linear in dB), EGT-controlled sustain release, fast key-scale rate, 256-entry log-sin table per quadrant — are modeled directly. The pieces Wolf3D doesn't use (rhythm mode, CSM, NTS) are skipped on purpose. Two independent chip instances run simultaneously, one for music and one for AdLib SFX, so triggering an effect never glitches the music's register state.

**Stereo and panning.** OPL2 is mono, so `fill_ticked` duplicates each generated sample to both channels. Digi slots carry per-slot `gain_l` / `gain_r` derived from the pan parameter and add into L and R independently. `sfx.trigger_at` projects the source-to-player vector onto the camera-plane axis to compute pan, so an enemy visible on the right of the screen pans right — same projection the raycaster uses to place its sprite, by design.

**Slot management.**

- **AdLib SFX** runs one chunk at a time on its dedicated chip. New triggers honour an `SD_PlaySound`-style priority gate: a strictly lower priority is dropped, equal-or-greater preempts. So an incidental wall bump can't trample an in-flight pickup confirmation, but cross→cross retriggers restart audibly.
- **Digi** has 4 slots. Slot selection is: (1) if the same `sound_num` is already playing in any slot, rewind that slot in place and update its pan — no overlap, no stacking; (2) otherwise pick the first idle slot; (3) otherwise steal slot 0. The dedup in step 1 keeps held-down wall-bump retriggers from burning through all four slots in a few hundred ms, so a single spammed effect can't crowd out every other digitized sound.

**Loudness alignment.** Digi's `pcm_scale = 100` places a centered 8-bit PCM peak in the same loudness neighborhood as a typical multi-channel music passage. It's set by ear roughly 2 dB below strict Sound-Blaster parity (~128), which felt slightly hot against level music; a few PCM cues that still stood out at 100 (notably doors) get per-sound attenuation in `sfx.fc` rather than dragging the global scale lower and underweighting pickups / weapon fires / enemy deaths. (It was historically `172`, calibrated against the OPL2's old clamped ±22000 output before the emulator rewrite removed the internal clamp.) Music, AdLib SFX, and digi therefore sit at roughly equal hardware-mixer loudness, mirroring what the original Sound Blaster delivered through its analog mixer.

**Threading and latency.** Because SDL pulls samples on its own thread, there's no queue to keep topped up and no backpressure logic — the callback fills exactly what the device asks for each time. End-to-end latency is the device buffer (`audio_buffer_frames = 1024` ≈ 21.3 ms at 48 kHz, chosen to match PipeWire's default graph quantum so our wakeups align 1:1 with the graph instead of beating against it) plus whatever the OS audio layer stacks underneath; drop it to 512 or 256 for snappier SFX, or raise it further if a CPU-starved audio thread (e.g. WSLg under software rendering) misses its deadline and you hear underruns. The one hard rule is the lock: every main-thread mutation of audio state runs inside `SDL_LockAudioDevice` / `SDL_UnlockAudioDevice`, and the loop releases the lock *before* the expensive render so the callback runs fully concurrent with the 3D pass and its vsync wait. Music chunk swaps (phase change) happen under that lock — the new IMF player is loaded and the outgoing one is handed to the callback as `music_prev`, which crossfades it out over `music_xfade_samples` (256 samples, ~5 ms) so the track change doesn't click.

### Customising the quit prompt

Selecting **QUIT** from the main menu opens an "are you sure?" modal with a randomly-rolled tagline (a nod to the original game's tongue-in-cheek confirm prompts). The built-in pool ships twenty-seven wholesome / playful taglines. To use your own pool, drop a newline-delimited file at `~/.wolf-fc/quit-prompts` — one tagline per line; blank lines and surrounding whitespace are ignored. A missing file or a file with no non-blank lines falls back to the built-in pool.

## License

The wolf-fc source code is licensed under the **BSD 2-Clause License** — see [`LICENSE`](LICENSE) for the full text. Copyright © 2026 Stephen Swensen.

Wolfenstein 3D itself has a complicated licensing history: the original id Software source release is under id's "Limited Use Software License" (educational use only, no commercial exploitation), and the widely-used port **Wolf4SDL** is under the **GPL v2**. Both are copyleft relative to BSD and would be incompatible with this project's license if we incorporated code from them. We've been careful to avoid that.

### What is original

All engine logic in this repo is written from scratch in FC. In particular:

- **Rendering** — the DDA raycaster, sprite renderer (`t_compshape` decoder), HUD, weapon overlay, dynamic-factor supersample upscaler, and distance shading are original implementations.
- **Audio** — the OPL2 (YM3812) FM synth in [`opl2.fc`](opl2.fc) is from-scratch, not a port of Nuked OPL3 (LGPL, used by Wolf4SDL) or MAME's OPL cores. The IMF / AdLib SFX / digitized-sound drivers in [`sound.fc`](sound.fc) are original.
- **PNG writer** ([`png.fc`](png.fc)) — pure-FC implementation of the PNG + zlib specs (CRC-32, Adler-32, stored deflate).
- **Game code** — player movement, collision, door/push-wall animation, pickups, weapon cycling, level transitions, and the test-mode command interpreter are original.
- **SDL2 bindings** ([`sdl2.fc`](sdl2.fc)) — author-written FC declarations against SDL2's C headers. SDL2 itself is zlib-licensed and linked dynamically, not vendored.

No file in this repo is a translation, transcription, or line-by-line port of any file in Wolf4SDL or the id Software release.

### Honest caveats

A handful of small **data tables** that encode the original game's design are present verbatim, because any faithful reproduction needs the same values:

- The 256-entry VGA palette in [`data.fc`](data.fc) (identical to Wolf4SDL's `wolfpal.inc` and id's original palette).
- `ceil_table` in [`render.fc`](render.fc) (per-level ceiling colors — identical to `vgaCeiling[]` in Wolf4SDL's `wl_draw.cpp`).
- `songs` in [`ui.fc`](ui.fc) (per-level music assignments — identical to `songs[]` in Wolf4SDL's `wl_play.cpp`).
- `par_times` in [`cutscenes.fc`](cutscenes.fc) (per-level par times, driving the tally screen's `PAR` line and the time bonus — the original's `parTimes[]` minutes converted to whole seconds).

These are short tables of indices and color values, not code. The U.S. copyright view of small factual data tables is limited (*Feist v. Rural*), but the selection and ordering of music per level is arguably a creative choice, so we flag it rather than hand-wave it. Anyone who needs maximum licensing purity can replace these tables without touching engine code.

The **Carmack and RLEW decompressors** in [`data.fc`](data.fc) implement publicly-documented file-format algorithms (the Wolf3D map formats, described in third-party modding references). Our code was written against those descriptions and naturally has the same algorithmic structure as every other implementation — including Wolf4SDL's — because the format dictates the steps. No code was copied.

### Dirty room, not clean room

In the interest of full honesty about method: this is a *dirty-room* reimplementation, not a clean-room one. We read Wolf4SDL and the id source to learn *how the game behaves* — file formats, AI state machines, scoring, timing — and then wrote our own FC from that understanding. We did not copy, paraphrase line-for-line, or translate; the expression in this repo is ours. But we also did not follow the strict clean-room ritual (one team documents behavior, a separate team that has never seen the original implements it) that would let us *prove* that independence. We consulted the copyleft sources directly, in good faith, for their ideas rather than their code.

We have also, from time to time, scrubbed our own comments of references to specific GPL filenames and functions — cross-checking breadcrumbs like "matches such-and-such in `wl_draw.cpp`" that accumulate during development. Since deleting those can look like covering tracks, the *why* is worth stating plainly. It is partly aesthetic: we would rather the source read as its own work than as an annotated diff against someone else's. And it is partly a wish to keep some distance from the copyleft material instead of binding ourselves more tightly to it by naming it throughout — a small hedge against being lured any further into the entanglement we are trying to avoid. The scrubbing is all in the public git history; none of it is concealed, and that openness is the point.

The honest bottom line: this is an earnest, original clone, built by learning the game's design from copyleft sources without copying their code. We believe the result is clean — and we would rather acknowledge outright that the dirty-room path makes that harder to *prove* than a clean-room one would, than imply a rigor we did not practice.

### Game data files

The `.WL6` data files are copyrighted by id Software and are **not** included in this repository. Users must supply their own from a legitimately-obtained copy of Wolfenstein 3D (e.g. the Steam or GOG release). The wolf-fc binary is useless without them.

### Summary

The wolf-fc engine is BSD-2, and to the best of our understanding it carries no GPL or Limited-Use-License obligations: the small data tables noted above are the only verbatim overlap with id's original release, and the rest is original FC code. We hold that belief in good faith while acknowledging the dirty-room caveat above — we learned from the copyleft sources without copying them, but did not practice the clean-room rigor that would let us prove that independence beyond argument.
