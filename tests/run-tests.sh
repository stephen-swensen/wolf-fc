#!/usr/bin/env bash
# Wolf-FC regression tests.
#
# Runs the game binary in headless --test mode against a set of scripted
# scenarios and asserts on patterns in the stdout dumps. Covers spawn
# tables, pickups, doors, elevator, combat (hitscan + enemy AI), and the
# movement edge cases that have previously regressed (door straddle,
# mutual deadlock on an enemy walking onto the player).
#
# Usage:
#   ./tests/run-tests.sh              # run all
#   ./tests/run-tests.sh -v           # verbose: print every output
#   ./tests/run-tests.sh -k doors     # only tests whose name contains 'doors'
#
# Determinism: in --test mode the game seeds both PCG32 streams (enemy AI
# and face animation) with 0, so scripted scenarios reproduce bit-identically
# across runs. Tests that assert on exact HP / position values rely on this;
# when you change enemy-AI code in a way that shifts the RNG-call order,
# expect to update the expected values below. This is easier than making
# every test robust to RNG order, and the failure is loud rather than silent.

set -u

cd "$(dirname "$0")/.."

VERBOSE=0
FILTER=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -v|--verbose) VERBOSE=1; shift ;;
        -k) FILTER="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,/^$/p' "$0" | sed 's|^# \?||'
            exit 0 ;;
        *) echo "unknown flag: $1" >&2; exit 2 ;;
    esac
done

# Always run `make -s` so the test binary is up-to-date with the current
# source tree. Make's dep graph means this is a no-op when nothing has
# changed, so there's no separate cache to bust on stale-binary scenarios.
# `make print-bin` returns the per-OS binary path (build/linux/, build/
# windows/, ...) so a shared source tree can hold both.
WOLF_DIR="$(cd "$(dirname "$0")/.." && pwd)"
(cd "$WOLF_DIR" && make -s) || { echo "build failed" >&2; exit 2; }
BIN="$WOLF_DIR/$(cd "$WOLF_DIR" && make -s print-bin)"

# Isolate the test's save / screenshot directory so the suite can't stomp on
# the real user's saves. The binary honours WOLF_FC_HOME as an override for
# its per-user data root; we point it at a throwaway temp dir and wipe the
# dir on exit. Previously we rm'd $HOME/.wolf-fc/saves/slot_*.sav directly,
# which ate real user saves (and the listsaves-occupied test also actively
# wrote into slot 6 of the real directory).
WOLF_FC_TEST_HOME="$(mktemp -d -t wolf-fc-tests.XXXXXX)"
export WOLF_FC_HOME="$WOLF_FC_TEST_HOME"
trap 'rm -rf "$WOLF_FC_TEST_HOME"' EXIT

pass=0
fail=0
skipped=0
failures=()

# Run the binary with the given test-mode arguments and capture stdout+stderr.
# Args are passed through word-split on purpose so callers can pass a single
# space-separated command string.
run_cmd() {
    # shellcheck disable=SC2086
    "$BIN" --test $1 2>&1
}

report_fail() {
    local name="$1" expected="$2" actual="$3"
    fail=$((fail + 1))
    failures+=("$name")
    printf "  \033[31mFAIL\033[0m %s\n" "$name"
    printf "    expected: %s\n" "$expected"
    printf "    output:\n%s\n" "$(printf '%s' "$actual" | sed 's/^/      /')"
}

report_pass() {
    local name="$1" actual="$2"
    pass=$((pass + 1))
    printf "  \033[32mok\033[0m   %s\n" "$name"
    if [[ $VERBOSE -eq 1 ]]; then
        printf '%s\n' "$actual" | sed 's/^/       /'
    fi
}

skip() {
    local name="$1"
    if [[ -n "$FILTER" && "$name" != *"$FILTER"* ]]; then
        skipped=$((skipped + 1))
        return 0
    fi
    return 1
}

# assert_contains NAME CMD "EXPECTED-SUBSTRING"
assert_contains() {
    local name="$1" cmd="$2" expected="$3"
    skip "$name" && return
    local out; out=$(run_cmd "$cmd")
    if grep -qF -- "$expected" <<< "$out"; then
        report_pass "$name" "$out"
    else
        report_fail "$name" "contains: $expected" "$out"
    fi
}

# assert_not_contains NAME CMD "UNWANTED-SUBSTRING"
assert_not_contains() {
    local name="$1" cmd="$2" unwanted="$3"
    skip "$name" && return
    local out; out=$(run_cmd "$cmd")
    if grep -qF -- "$unwanted" <<< "$out"; then
        report_fail "$name" "does NOT contain: $unwanted" "$out"
    else
        report_pass "$name" "$out"
    fi
}

# assert_regex NAME CMD 'REGEX'   (posix-extended, like grep -E)
assert_regex() {
    local name="$1" cmd="$2" pattern="$3"
    skip "$name" && return
    local out; out=$(run_cmd "$cmd")
    if grep -qE -- "$pattern" <<< "$out"; then
        report_pass "$name" "$out"
    else
        report_fail "$name" "regex: $pattern" "$out"
    fi
}

# ----------------------------------------------------------------------
# Tests
# ----------------------------------------------------------------------

section() { printf "\n\033[1m%s\033[0m\n" "$1"; }

section "spawn"
# `--test` mode initialises difficulty to gd_hard so all three tile tiers
# spawn — gives the fullest possible enemy roster for index-based asserts.
# (Interactive launches default to gd_medium; see the difficulty section
# below.)
assert_contains "spawn:enemy-count"           "enemies" "total=38"
assert_contains "spawn:kind-breakdown"        "enemies" "guard=33 officer=0 ss=0 dog=5 mutant=0"
assert_contains "spawn:one-pre-killed-corpse" "enemies" "dead=1"
assert_contains "spawn:player-at-start"       "state"   "pos=( 29.5000,  57.5000)"
assert_contains "spawn:starting-hp-100"       "state"   "health=100"
assert_contains "spawn:starting-ammo-8"       "state"   "ammo=8"
assert_contains "spawn:starting-weapon-1"     "state"   "weapon=1 best=1"

section "pickups"
assert_contains "pickup:food-heals-10"        "sethp:50 goto:28,51 wait:1 state" "health=60"
assert_contains "pickup:food-ignored-at-full" "goto:28,51 wait:1 state"   "health=100"
# Dropped clips (bo_clip2) give half the ammo of a map-placed clip: +4, not +8.
# Kill the guard at (28,62) with three point-blank pistol shots (ammo drops
# from 50 to 47), then walk up to the drop (items are taken from the tile
# in front of you, the original way). Final ammo should be 51 (47 + 4). A
# map-placed clip would leave it at 55.
assert_contains "pickup:dropped-clip-gives-4-ammo" \
    "goto:30,62 turnr:180 setammo:50 fire wait:15 fire wait:15 fire wait:15 goto:29,62 wait:1 state" \
    "ammo=51"
# bo_fullheal (the "one up" sprite at (14,55) on E1M1) grants full heal +
# 25 ammo + one life + a treasure pickup. With starting ammo=8 the pickup
# caps to 33, lives 3 -> 4.
assert_contains "pickup:extra-life-grants-ammo-and-life" \
    "goto:13,55 wait:1 state" \
    "health=100 ammo=33 score=0 lives=4"
assert_contains "pickup:extra-life-counts-as-treasure" \
    "goto:13,55 wait:1 counters" \
    "treasures=1/23"
# bo_gibs (tiles 57 & 61) heals +1 HP only when the player is at or below
# 10 HP. E1M2 has a single gibs at (60,39). At full HP the pickup is
# refused (sprite stays on the floor). At HP=10 it's accepted and heals
# to 11. At HP=5 it heals to 6.
assert_contains "pickup:gibs-refused-above-threshold" \
    "setlevel:1 goto:59,39 turnr:90 wait:1 state" \
    "health=100"
assert_contains "pickup:gibs-accepted-at-threshold" \
    "setlevel:1 sethp:10 goto:59,39 turnr:90 wait:1 state" \
    "health=11"
assert_contains "pickup:gibs-accepted-below-threshold" \
    "setlevel:1 sethp:5 goto:59,39 turnr:90 wait:1 state" \
    "health=6"
# Cross pickup at (7,14) on E1M1 awards 100 score. Coverage for the
# treasure branch of pickups.check (the other three treasures
# exercise the same path).
assert_contains "pickup:cross-awards-100-score" \
    "goto:6,14 wait:1 state" \
    "score=100"
# The pickup rule itself: standing on an item takes nothing, and neither
# does having it beside you; it has to be ahead.
assert_contains "pickup:standing-on-item-takes-nothing" \
    "goto:7,14 turnl:90 wait:1 pickups" \
    "(7,14) kind=cross"
assert_contains "pickup:item-beside-you-is-left" \
    "goto:6,14 turnl:90 wait:1 pickups" \
    "(7,14) kind=cross"
# An enemy killed in an open doorway drops its clip on the door's own tile,
# and rays passing through the open door mark that tile, so the clip can be
# taken. Guard [18] is lured into the door at (43,33) (see
# doors:auto-close-waits-for-actor-to-clear) and killed there; the one shot
# that woke it leaves 49 rounds, and the drop makes 53.
DOORWAY_KILL="iddqd goto:41,33 wait:3 setammo:50 fire wait:60 goto:44,33 wait:320 goto:41,33 killenemy:18"
assert_contains "pickup:doorway-drop-lands-on-door-tile" \
    "$DOORWAY_KILL wait:1 pickups" \
    "(43,33) kind=clip_small"
# The drop sits at the tile's centre (43.5,33.5), not on the body, which fell
# mid-step at x=43.344: from (41.5,33.5) that is exactly two tiles off.
assert_contains "pickup:drop-lands-on-tile-centre" \
    "$DOORWAY_KILL probe" \
    "tile(43,33) page=134 walk d=2.000"
assert_contains "pickup:doorway-drop-is-collected" \
    "$DOORWAY_KILL goto:42,33 wait:1 state" \
    "ammo=53"

section "static-sprites"
# Wolf3D blocking decorations (barrels, wells, tables, etc.) stop the player.
# A blocking sprite sits at tile (37,22) on E1M1.
# The decoration owns its whole tile (the original's rule), so the player's
# 0.34375 bbox can't cross x = 36.656 — and the first 0.16-tile step from the
# tile centre already would, so the player doesn't budge.
assert_contains "static:blocks-player" \
    "goto:36,22 fwd:60 state" \
    "pos=( 36.5000,  22.5000)"

section "doors"
assert_contains "door:elevator-switch"        "goto:25,47 space wait:40 facetile phase" "phase=intermission"
assert_contains "door:walk-all-the-way-through" \
    "fwd:15 space wait:40 fwd:20 state" "pos=( 34.7872,  57.5000)"
# Door straddle used to trap the player: walk through a door but stop with
# bbox-yh still poking into the door tile, then wait past door_stay_time.
# Before the fix, the door closed on the bbox and player_blocked_by_map
# rejected every subsequent move. Now the close check uses bbox overlap,
# so the door stays open while the player is straddling. The player's
# forward motion succeeds past the straddle pos (34.5, 37.8).
assert_not_contains "door:straddle-does-not-lock" \
    "sethp:1000 goto:34,40 turnl:90 fwd:15 space wait:40 fwd:16 wait:200 fwd:10 state" \
    "pos=( 34.5000,  37.8000)"

# The use key on a door follows the original's operate rule: an open or
# opening door starts closing, a closing one reverses back to opening, and
# a close is refused (silently) while anything is in the doorway — here the
# player straddling the tile edge (x=42.98, radius 0.34 reaches into 43).
# The auto-close timer is held off by the same rule.
assert_contains "doors:use-closes-open-door" \
    "goto:42,33 space wait:35 space facetile" \
    "tile=137 next_level=0 door=closing"
assert_contains "doors:use-closes-opening-door" \
    "goto:42,33 space wait:2 space facetile" \
    "tile=137 next_level=0 door=closing"
assert_contains "doors:use-reopens-closing-door" \
    "goto:42,33 space wait:35 space wait:5 space facetile" \
    "tile=137 next_level=0 door=opening"
assert_contains "doors:close-refused-with-player-in-doorway" \
    "goto:42,33 space wait:35 fwd:3 space facetile" \
    "tile=137 next_level=0 door=open"
assert_contains "doors:auto-close-waits-for-player-to-clear" \
    "goto:42,33 space wait:35 fwd:3 wait:190 facetile" \
    "tile=137 next_level=0 door=open"
# A live actor in the doorway holds it open too: the patrolling guard woken
# by a shot at (41,33) chases the player through the door at (43,33), opens
# it, and then holds station in the doorway (the one-tile stand-off keeps
# it from stepping onto the player at (44,33)) — so the door never gets to
# auto-close. God mode so the player survives the point-blank fire.
assert_contains "doors:auto-close-waits-for-actor-to-clear" \
    "iddqd goto:41,33 wait:3 setammo:50 fire wait:60 goto:44,33 wait:320 goto:43,33 probe" \
    "tile (43,33) = 137 (DOOR:open)"

section "push-walls"
# The use-key quantizes the heading to a single cardinal direction
# (dominant axis wins) exactly like the original's Cmd_Use, so the
# push target is always the orthogonally-adjacent tile and a secret
# wall only ever slides along one cardinal. The old code derived the
# facing tile from the raw heading vector and thresholded each axis
# independently at 0.5 — a near-diagonal heading could pick a diagonal
# neighbour AND hand try_push a diagonal (dx,dy), sliding a secret
# through cell corners into a slot that stranded the rest of the level.
# E1L1's pushwall at (17,50) is pushable due-east or due-west; here the
# player stands on its east floor tile (18,50) with a west-south-west
# heading (turnl:215 ~ (-0.82,+0.57)). Dominant axis is X, so the use
# target is the WEST neighbour (17,50) and the slide must run due west.
assert_contains "pushwall:angled-heading-targets-cardinal-tile" \
    "setlevel:0 goto:18,50 turnl:215 facetile" "facing=(17,50)"
# The wall slides two tiles due west and stops at (15,50). Before the
# fix this heading targeted (17,51) — not a pushable tile — so nothing
# moved at all.
assert_contains "pushwall:angled-heading-slides-due-west" \
    "setlevel:0 goto:18,50 turnl:215 space wait:90 goto:15,50 probe" \
    "tile (15,50) = 1 (WALL)"
# The diagonal corner (15,52) the buggy SW slide clipped through stays
# open floor — the secret only ever moves along the cardinal axis.
assert_contains "pushwall:no-diagonal-corner-slide" \
    "setlevel:0 goto:18,50 turnl:215 space wait:90 goto:15,52 probe" \
    "tile (15,52) = 0 (open)"

section "combat:player-fires"
assert_contains "hitscan:pistol-point-blank-kills-guard" \
    "goto:30,62 turnr:180 setammo:50 fire wait:15 fire wait:15 fire state" \
    "score=100"
# Knife into an UNAWARE guard: the roll is 10 here, but a sneak attack
# (target still standing / patrolling) does double damage, so 25 → 5.
# Waking keeps the guard's east-facing heading (dir=0) and, being point
# blank, it opens fire on its very next think.
assert_contains "hitscan:knife-at-1-tile-damages-guard" \
    "goto:29,62 turnr:180 setweapon:0 fire wait:10 enemylist" \
    "[37] (28,62) kind=guard state=chase dir=0 hp=7"
# The aim window is angular (±8.3° of the crosshair), not a fixed lateral
# band. From (28.5,60.5) facing due east, guard [36] at (39.5,61.5) sits
# 5.2° off-axis and a full tile off the aim line at ~10.8 tiles — well
# inside the window (~1.6 tiles wide there). The seeded first roll beats
# the long-range miss check, and the sneak-attack doubling turns the
# damage roll into a one-shot kill. 10° off-axis (turnl:5) is outside
# the window and never even reaches the roll.
assert_contains "hitscan:angular-window-lands-long-off-axis-shot" \
    "goto:28,60 setammo:50 fire wait:5 enemylist" \
    "[36] (39,61) kind=guard state=die"
assert_regex "hitscan:angular-window-rejects-10deg-off-axis" \
    "goto:28,60 turnl:5 setammo:50 fire enemylist" \
    '\[36\] \(39,61\) kind=guard state=[a-z]+ dir=[0-9] hp=25'
# Knife is a 1.5-tile-range melee. At 2-tile distance the hitscan misses
# but the guard wakes to sight — verify HP is unchanged (25) rather than
# asserting a specific post-wake AI state (those RNG-roll into shoot/chase).
assert_regex "hitscan:knife-at-2-tiles-misses" \
    "goto:30,62 turnr:180 setweapon:0 fire wait:10 enemylist" \
    '\[37\] \(28,62\) kind=guard state=(chase|shoot|stand) dir=[0-9]+ hp=25'

section "combat:enemy-sight"
# last_visible — the "player can see me, so the shot is dodgeable" flag
# that picks the steeper sight-falloff in fire_at_player — is refreshed in
# the sim path (ai.update_enemies, post-move), not in billboards.build.
# That keeps it live in headless --test mode, where nothing ever renders.
# Before the fix the flag was only written from the render path, so it
# stayed false forever under --test and the falloff=16 branch was dead.
# Facing the guard marks it visible; facing away clears it.
assert_regex "ai:sight-flag-set-when-player-faces-enemy" \
    "goto:29,62 turnr:180 wait:1 enemylist" \
    '\[37\] \(28,62\) kind=guard .* vis=1'
assert_regex "ai:sight-flag-clear-when-player-faces-away" \
    "goto:29,62 wait:1 enemylist" \
    '\[37\] \(28,62\) kind=guard .* vis=0'

# Fake Hitlers spawn facing north and wake on sight only (every boss is
# an ambush actor), and the facing test for a cardinal heading is a
# half-plane: a player anywhere south of a north-facing actor is behind
# him. Three of E3M9's five are reached from the south, so they stand
# there until the player reaches their row (or within 1.5 tiles on both
# axes, which needs no facing test) or a shot lands. Fake [8] at (26,41):
# from the room's south row he is blind; on his own row he sees; a tile
# south of him he senses anyway.
assert_regex "ai:fake-hitler-blind-to-the-south" \
    "setlevel:28 goto:30,42 turnl:180 wait:40 enemylist" \
    '\[8\] \(26,41\) kind=hitler_fake state=stand'
assert_regex "ai:fake-hitler-sees-along-his-row" \
    "setlevel:28 goto:30,41 turnl:180 wait:5 enemylist" \
    '\[8\] \(26,41\) kind=hitler_fake state=chase'
assert_regex "ai:fake-hitler-senses-point-blank-from-behind" \
    "setlevel:28 goto:26,42 wait:5 enemylist" \
    '\[8\] \(26,41\) kind=hitler_fake state=chase'

section "combat:enemies-attack"
assert_contains "ai:dog-bites-on-contact" \
    "goto:45,34 turnr:90 wait:120 state" \
    "health=82"
# Player pressed against the west wall of the (44,34) corridor — pos_x lands
# at ~44.39, so the dog at (45,34) starts adx ≈ 1.11, just outside the
# lunge gate at its tile center. Dog must close the gap and bite. With the
# OG-faithful walk-check behaviour (contact-attack kinds may step onto the
# player's tile), the dog walks west directly; without it the dog detours
# north through (45,33) and back, which still gets there in this open
# geometry but stalls in tighter corridors where N/S detour is also walled.
assert_contains "ai:dog-closes-against-wall" \
    "goto:44,34 back:1 wait:60 enemylist" \
    "[19] (45,34) kind=dog state=shoot"
# Both stand guards in area 2 wake within 40 ticks of the player stepping
# into view. The near one (2 tiles away) has usually already rolled into
# its attack by then, so accept chase OR shoot — either proves the wake.
assert_regex "ai:guard-wakes-on-sight:far" \
    "goto:28,60 turnl:90 wait:40 enemylist" \
    '\[36\] \([0-9]+,[0-9]+\) kind=guard state=(chase|shoot)'
assert_regex "ai:guard-wakes-on-sight:near" \
    "goto:28,60 turnl:90 wait:40 enemylist" \
    '\[37\] \(28,62\) kind=guard state=(chase|shoot)'
# Dodge approach: an enemy that can see the player and didn't fire weaves
# in rather than walking a straight line. Guard [36] wakes with the player
# to its west-north-west; its first heading is the closing diagonal
# (dir=3, northwest) — a straight chase would have picked due west.
assert_contains "ai:sighted-enemy-opens-with-closing-diagonal" \
    "goto:28,60 turnl:90 wait:20 enemylist" \
    "[36] (39,61) kind=guard state=chase dir=3"
assert_contains "ai:sustained-fire-kills-player" \
    "goto:28,60 wait:600 state" \
    "lives=2"
# Wake the patrolling guard [18] (heading west at (38,33)) with a shot from
# (41,33) — timed to land outside its walk-cycle hold beats, which don't
# listen — so it turns east toward the noise; then teleport to the far side
# of the door at (43,33) and wait for its chase path to push through: the
# door should no longer be closed (the original's chase step opens any door
# in its way). Woken with the player behind a shut door instead, the guard
# would keep walking west: with no line to the player the chase selector
# treats a full reversal as the last resort.
assert_regex "ai:guards-open-doors-while-chasing" \
    "goto:41,33 wait:3 setammo:50 fire wait:60 goto:44,33 wait:200 goto:43,33 probe" \
    'tile \(43,33\) = 137 \(DOOR:(opening|open)\)'
# Dogs cannot open doors in the original and treat closed ones as walls.
# Wake the dog at (45,34) and place the player past the door — the dog should
# pace near the door but never open it, so (43,33) stays closed.
assert_contains "ai:dogs-cannot-open-doors" \
    "goto:45,34 wait:5 goto:42,33 wait:150 goto:43,33 probe" \
    "tile (43,33) = 137 (DOOR:closed)"
# Floor-arrow path markers (plane-1 90..97) redirect patrolling enemies to the
# encoded direction. Dog [19] spawns at (45,34) walking west; arrows at (44,34)
# and (46,34) bounce it back and forth. Dogs patrol at their own fast gait
# (~1.6 tiles/s, hold beats included), so the round trip takes ~100 ticks;
# at 200 the dog has just reached the (46,34) arrow and been turned west —
# reaching x=46 at all proves the (44,34) arrow already redirected it east.
# Player teleports to the far corner so the dog never enters chase.
assert_regex "ai:patrol-arrow-redirects-dog" \
    "goto:29,57 wait:200 enemylist" \
    '\[19\] \(4[46],34\) kind=dog state=path dir=[0-7]'
# Noise propagation: just standing at the spawn never wakes a guard whose
# sight cone misses the player. Firing a pistol from the same spot is meant to
# wake every non-AMBUSH guard in the player's currently-connected area set
# (the original's sight check short-circuits on noise). The two stand guards in area 2
# at (28,62) and (39,61) should both flip to chase. We assert the diff so the
# test stays meaningful even if level layout changes the absolute counts.
assert_contains "ai:no-wake-without-noise-or-sight" \
    "wait:10 enemies" \
    "chase=0"
assert_contains "ai:firing-wakes-guards-in-connected-area" \
    "setammo:50 fire wait:40 enemies" \
    "chase=2"
# A hit on a sleeping actor that survives it is the original's other route
# into first-sighting: the guard takes the sneak-attack double damage
# (1 → 2, so 25 → 23), flinches, and shouts its alert vocal (digi 0 is the
# guard's "Halt!") exactly as if it had spotted the player.
assert_contains "ai:survived-sneak-hit-doubles-damage" \
    "hurtenemy:37,1 enemylist" \
    "[37] (28,62) kind=guard state=pain dir=0 hp=23"
assert_contains "ai:survived-sneak-hit-plays-alert-vocal" \
    "hurtenemy:37,1 digi_slots" \
    "slot 0: playing=1 sound=0"
# The original's per-actor think gate: an actor that has never been drawn
# (`act=0`) stops thinking entirely while its room is cut off from the
# player's by closed doors. Patrollers spawn active; standing spawns earn
# the flag on their first frame on screen.
assert_regex "ai:patrol-spawns-active" \
    "enemylist" \
    '\[19\] \(45,34\) kind=dog state=path .* act=1'
assert_regex "ai:standing-spawn-not-active" \
    "enemylist" \
    '\[30\] \(48,45\) kind=guard state=stand .* act=0'
# Player in area 1 at (42,33) opens the door at (43,33) into area 4, turns
# his back on it and fires. Guard [30] at (48,45) in area 4 hears the shot
# and closes in — never on screen, so still act=0 — until the door auto-
# closes (open 32 ticks after the press, held 150, shut 32 later — about
# tick 220), at which point it freezes mid-chase and stays put until the
# door is opened again.
# The dog patrolling area 4 is killed first (before the door opens, so the
# kill's noise reaches nobody) — otherwise it ends up in the doorway and,
# as in the original, a body in the doorway holds the door open. God mode
# keeps the player alive under the fire from the room's other guards.
NOISE_THROUGH_DOOR="iddqd goto:42,33 killenemy:19 space wait:5 turnl:180 setammo:50 fire"
assert_contains "ai:never-drawn-guard-chases-while-door-open" \
    "$NOISE_THROUGH_DOOR wait:240 enemylist" \
    "[30] (47,39) kind=guard state=chase dir=2 hp=25 area=4 vis=0 act=0"
assert_contains "ai:door-shuts-behind-the-noise" \
    "$NOISE_THROUGH_DOOR wait:240 goto:43,33 probe" \
    "tile (43,33) = 137 (DOOR:closed)"
assert_contains "ai:never-drawn-guard-freezes-once-disconnected" \
    "$NOISE_THROUGH_DOOR wait:400 enemylist" \
    "[30] (47,39) kind=guard state=chase dir=2 hp=25 area=4 vis=0 act=0"
assert_contains "ai:reconnecting-resumes-frozen-guard" \
    "$NOISE_THROUGH_DOOR wait:400 turnl:180 space wait:90 enemylist" \
    "[30] (47,35) kind=guard state=chase"

section "weapons:auto-restore"
# Running out of ammo drops the player to the knife; grabbing the clip that
# a killed guard dropped should swap them back to their best firearm (pistol
# by default). Kill guard at (28,62), zero out ammo + drop to knife, then
# step onto the drop tile and check the weapon slot bounces back to 1.
assert_contains "weapon:ammo-pickup-restores-from-knife" \
    "goto:30,62 turnr:180 setammo:50 fire wait:15 fire wait:15 fire wait:15 setammo:0 setweapon:0 goto:29,62 wait:1 state" \
    "weapon=1"
# The re-arm follows the original's gate: the attack *frame index*, which is
# 0 both while idle and through a cycle's first entry. Dropping to the knife,
# pressing fire, and walking onto the clip two ticks later grabs it inside
# that first entry, so the gun comes back immediately (and the rest of the
# cycle plays out on its frame table). `setfire:` holds the trigger across
# the fwd: so this is the real walk-and-swing case.
DRY_AT_DROP="goto:30,62 turnr:180 setammo:3 fire wait:15 fire wait:15 fire wait:15"
assert_regex "weapon:ammo-pickup-rearms-on-first-attack-frame" \
    "$DRY_AT_DROP fwd:4 setfire:1 fwd:2 state" \
    "ammo=4 .*weapon=1"
# Past that first entry the swap waits for the cycle's last frame — the same
# deferral the original has for attack frames 1-3. Mid-swing the knife stays
# out even though the clip is already in the belt.
assert_regex "weapon:ammo-pickup-mid-swing-keeps-knife" \
    "$DRY_AT_DROP setfire:1 fwd:6 state" \
    "ammo=4 .*weapon=0"
# ...and the cycle's last frame hands the gun back (24 tics = 12 ticks in).
assert_regex "weapon:ammo-pickup-rearms-at-cycle-end" \
    "$DRY_AT_DROP setfire:1 fwd:12 state" \
    "ammo=4 .*weapon=1"

# MG pickup also upgrades the player's best-weapon ceiling. We don't have
# SS on E1M1 to drop one naturally, so exercise the pickup path using the
# tile-50 machine-gun sprite in plane 1 — level 0 has none either; skip.
# TODO: add a minimal plane-1 injection helper, or test on a level that
# features the pickup. For now this is a coverage gap.

section "level-transition"
# Walk onto the elevator, press space, wait. The interactive loop handles
# next_level transition but --test mode exits before that — the facetile
# assertion above is the best we can do without adding a transition hook
# to testmode.run_cmd. Record this coverage gap explicitly.

section "map-probe (diagnostic command)"
# The 'probe' test command is itself a diagnostic aid — verify it at least
# produces parseable output. Without this, changes to FC union match
# syntax could silently break the diagnostic.
assert_contains "probe:prints-bbox"  "goto:29,57 probe" "bbox_tiles:"
assert_contains "probe:detects-wall" "goto:29,57 probe" "open"
# 'mapdump' prints the plan one row per line: walls, doors, the player
# and the enemies overlaid. E3M9's spawn row — the player, the first
# door, and the Fake Hitler waiting in the room beyond it.
assert_contains "mapdump:e3m9-spawn-row" \
    "setlevel:28 mapdump" \
    "#############@........D.........F........#...........###########"

section "death flow"
# Total enemy count on E1M1 (hard difficulty, the default) — 37 live + 1 corpse.
# total_kills mirrors the live count; corpses aren't counted.
assert_contains "counters:initial" "counters" "kills=0/37 secrets=0/5 treasures=0/23"
# Damaging the player drops their HP without changing phase.
assert_contains "damage:hp-drops-not-dying" \
    "sethp:5 counters phase" \
    "phase=playing"
# `kill` test command drops HP to 0 and flips to dying phase immediately.
assert_contains "death:kill-enters-dying" "kill phase" "phase=dying"
# After dying long enough (phase_timer >= death_anim_time = 2.2s = ~77 ticks),
# the level reloads and one life is consumed. Phase is back to playing.
assert_contains "death:restart-on-death-with-lives" \
    "kill wait:80 phase" \
    "phase=playing timer= 0.000 lives=2"
# Deaths spend lives; 4 deaths (3→2→1→0→high_scores) route through the
# CheckHighScore screen. Originally we landed on a placeholder "GAME OVER"
# phase here; matching the OG, ex_died now routes through high-scores.
assert_contains "death:high-scores-after-lives-exhausted" \
    "kill wait:80 kill wait:80 kill wait:80 kill wait:80 phase" \
    "phase=high_scores"
# `advance` from high-scores returns to the title screen (the OG's
# DemoLoop cycle would loop back to the title pic next; we collapse that
# to a direct return). Lives stay at 0 — there's no auto-restart, the
# player picks NEW GAME from the menu to play again.
assert_contains "death:advance-from-high-scores-returns-to-title" \
    "kill wait:80 kill wait:80 kill wait:80 kill wait:80 advance phase" \
    "phase=title"
# OG-style score rewind: dying with lives left rewinds the score to its
# value at the start of the current level (`oldscore`). Mirrors the
# original game's `gamestate.score = gamestate.oldscore` at the top of
# the original's restart loop. Killing one guard (+100) and then dying
# should leave the next life at score=0.
assert_contains "death:score-rewinds-to-oldscore-on-restart" \
    "killenemy:0 wait:80 state kill wait:80 state" \
    "score=0 lives=2"
# But the lethal life never runs `restart_current_level` — the high-
# scores screen sees the un-rewound score from the moment of death,
# matching the OG's `CheckHighScore(gamestate.score, ...)` call from
# the lives==-1 branch (which skips the score=oldscore line entirely).
# Earn 100 in the final life, die-for-good, verify score sticks at 100.
rm -f "$WOLF_FC_TEST_HOME/highscores"
assert_contains "death:final-life-score-survives-into-high-scores" \
    "kill wait:80 kill wait:80 kill wait:80 killenemy:0 wait:80 kill wait:80 state" \
    "score=100"
# Death-cam swing — the dying-phase camera rotates the player's heading
# toward the killer's latched (x, y), as in the original. Player spawns
# at (29.5, 57.5) facing east (1, 0); a killer due south rotates dir to
# (0, 1). 50 ticks at 1/35 dt is ~1.43s — past the 1.286s a 90° turn
# takes at 140 deg/s, so the rotation has fully landed.
assert_contains "death:swing-faces-killer-south" \
    "killby:29.5,67.5 wait:50 state" \
    "dir=(  0.0000,   1.0000)"
# 180° swing: killer due west. Worst-case rotation (1.286s ≈ 45 ticks).
assert_contains "death:swing-faces-killer-west" \
    "killby:19.5,57.5 wait:50 state" \
    "dir=( -1.0000,   0.0000)"
# A small offset shouldn't snap the camera — partial rotation after a
# few ticks proves it animates rather than jumping. Killer to the SE
# ~26.6° below east; after 5 ticks at 4 deg/tick = 20°, dir is partway
# (cos(-20°), sin(20°)) is wrong sign convention — for our y-down,
# rotating dir from (1,0) toward (cos(26.6°), sin(26.6°)) of ~5/(5√5)
# means dir_y goes positive small. We just assert dir_y > 0 by checking
# the printed value starts with " 0.3" (≈ sin(20°) = 0.342).
assert_regex "death:swing-animates-progressively" \
    "killby:39.5,62.5 wait:5 state" \
    'dir=\(  0\.93[0-9]+,   0\.34[0-9]+\)'
# `kill` (no killer position) leaves killer_active false, so the
# heading stays unchanged from before the kill — the synthetic test
# command intentionally skips the swing.
assert_contains "death:plain-kill-leaves-heading-alone" \
    "kill wait:50 state" \
    "dir=(  1.0000,   0.0000)"

section "intermission / level progression"
# Stepping onto the elevator + space transitions to intermission phase, but
# only after the ~1s pre-intermission freeze (elevator_wait_time) during
# which gameplay pauses so LEVELDONESND can play out in-world.
assert_contains "intermission:elevator-enters-intermission" \
    "goto:25,47 space wait:40 phase" \
    "phase=intermission"
# Level time accumulates in gp_playing and freezes during intermission.
# (wait:70 here straddles both the pre-delay freeze and the intermission
# itself; neither advances level_time, so the total stays at the fwd:70
# accumulation of 70/35 ticks plus the one `space` tick = ~2.03s.)
assert_regex "intermission:time-freezes-during-intermission" \
    "fwd:70 goto:25,47 space wait:70 counters" \
    'time=[ ]*2\.0[0-9]+'
# `advance` on intermission loads the next level (level_num increments).
assert_contains "intermission:advance-loads-next-level" \
    "goto:25,47 space wait:40 advance state" \
    "level=1"
# New level has its own enemy/secret/treasure totals.
assert_contains "intermission:new-level-resets-counters" \
    "goto:25,47 space wait:40 advance counters" \
    "kills=0/82 secrets=0/4 treasures=0/62"
# Entering intermission with time 0 awards full par-time bonus: par=90s →
# (90 - 0) * 500 = 45000 (500 points per second under par, as in the original).
assert_contains "intermission:par-time-bonus-awarded" \
    "goto:25,47 space wait:40 state" \
    "score=45000"
# Par times come straight from the original's table (minutes x 60).
# E1M4 is 3:30 = 210s, so an instant completion is worth 210 * 500.
assert_contains "intermission:par-time-e1m4-is-210s" \
    "setlevel:3 counters" \
    "par=210"
assert_contains "intermission:par-time-bonus-uses-level-par" \
    "setlevel:3 tabe wait:10 state" \
    "score=105000"
# Boss floors have no par in the original ("??:??" on the tally screen)
# and therefore earn no time bonus.
assert_contains "intermission:boss-floor-has-no-par" \
    "setlevel:8 counters" \
    "par=0"
# Secret-level intermission (exiting E3M10, map index 9 of episode 3) uses
# a completely different layout: flat 15000 bonus, no par / ratio tally.
# Matches the original's secret-floor tally: a flat 15000.
assert_contains "intermission:secret-floor-awards-15000" \
    "setlevel:29 tabe wait:10 state" \
    "score=15000"
# ...but a bonus floor is paid that flat sum instead of a tally, so it
# contributes nothing to the end-of-episode averages.
assert_contains "intermission:secret-floor-not-in-episode-averages" \
    "setlevel:29 tabe wait:10 epstats" \
    "epstats: levels=0"
# The floor an episode ends on skips the tally screen entirely: no
# completion bonus, and no share of the averages either. Only the eight
# ordinary floors count toward them.
assert_contains "intermission:boss-floor-earns-no-completion-bonus" \
    "setlevel:8 endepisode wait:2 state" \
    "score=0"
assert_contains "intermission:boss-floor-not-in-episode-averages" \
    "setlevel:8 endepisode wait:2 advance epstats" \
    "epstats: levels=0"
# An ordinary floor still records one entry.
assert_contains "intermission:ordinary-floor-recorded-in-averages" \
    "tabe wait:2 advance epstats" \
    "epstats: levels=1"

# The tally's ratio and 100%-bonus arms. E1M1 on Can I Play Daddy holds
# exactly 11 enemies, which is few enough to clear from a script, so this
# is the one place the "every enemy found" path is reachable in a test.
# `wait:60` puts 1 whole second on the clock against a 90-second par, so
# the time bonus is a fixed (90 - 1) * 500 = 44500 in both runs below and
# the only difference is the last kill.
KILL_ALL_E1M1="killenemy:0 killenemy:1 killenemy:2 killenemy:3 killenemy:4 killenemy:5 killenemy:6 killenemy:7 killenemy:8 killenemy:9 killenemy:10"
KILL_ALL_BUT_ONE_E1M1="${KILL_ALL_E1M1% killenemy:10}"

# 10 of 11: 1100 in kill points + 44500 time bonus, and no ratio bonus.
assert_contains "intermission:partial-kills-earn-no-ratio-bonus" \
    "setlevel:0 setdifficulty:0 $KILL_ALL_BUT_ONE_E1M1 wait:60 tabe wait:2 state" \
    "score=45600"
# 11 of 11: 1200 in kill points + the same 44500 + 10000 for the full
# kill ratio. The 10000 is the whole point of the pair.
assert_contains "intermission:full-kills-earn-the-ratio-bonus" \
    "setlevel:0 setdifficulty:0 $KILL_ALL_E1M1 wait:60 tabe wait:2 state" \
    "score=55700"
# The percentage itself floors rather than rounds: 10 of 11 is 90%, not 91%.
assert_contains "intermission:ratio-floors-the-percentage" \
    "setlevel:0 setdifficulty:0 $KILL_ALL_BUT_ONE_E1M1 wait:60 tabe wait:2 advance epstats" \
    "epslot 0: kr=90"
assert_contains "intermission:full-ratio-reads-100" \
    "setlevel:0 setdifficulty:0 $KILL_ALL_E1M1 wait:60 tabe wait:2 advance epstats" \
    "epslot 0: kr=100"

# Beating an episode on a floor-jump straight to its boss leaves no
# ordinary floors recorded, so the victory screen averages over nothing.
# It must still draw — the averages divide by the recorded count, and a
# zero divisor would abort rather than show a zero.
assert_contains "intermission:victory-screen-survives-zero-recorded-floors" \
    "setlevel:8 endepisode wait:2 advance ss:$WOLF_FC_TEST_HOME/victory.png" \
    "Saved"
# Advancing from the secret-floor intermission routes back via the
# elevator_back_to table rather than into map 10 of the next episode.
assert_contains "intermission:secret-floor-advances-back" \
    "setlevel:29 tabe wait:10 advance state" \
    "level=27"

section "counters"
# A kill increments the kills counter and awards score.
assert_contains "counters:kill-increments" \
    "goto:30,62 turnr:180 setammo:50 fire wait:15 fire wait:15 fire counters" \
    "kills=1/37"
# Treasure pickup counts.
assert_contains "counters:treasure-cross-pickup" \
    "goto:6,14 wait:1 counters" \
    "treasures=1/23"

section "difficulty"
# Test mode launches at gd_hard (3) for full-roster regression coverage,
# even though interactive launches default to gd_medium to match the
# OG difficulty-picker default. E1M1 has 38 live enemies + 1 pre-dead
# corpse at gd_hard.
assert_contains "difficulty:test-mode-defaults-hard" "enemies" "total=38"
# Lowering to gd_baby=0 filters out +36 and +72 tier tiles, leaving only
# base-tier tiles + the pre-dead corpse.
assert_contains "difficulty:baby-filters-higher-tiers" \
    "setdifficulty:0 enemies" \
    "total=12"
# Medium allows base + medium tier (+36) only; hard adds +72.
# E1M1: 11 base guards + 1 corpse + 7 medium = 19 + 2 dogs base + 1 medium = 21 at gd_medium.
assert_contains "difficulty:medium-allows-middle-tier" \
    "setdifficulty:2 enemies" \
    "total=21"

section "VGAGRAPH"
assert_contains "vgagraph:loads-150-chunks"     "vgtable"           "pic 87: 320x200"
assert_contains "vgagraph:statusbar-dims"       "vginfo:86"         "width=320 height=40"
assert_contains "vgagraph:title-dims"           "vginfo:87"         "width=320 height=200"
assert_contains "vgagraph:face-pic-dims"        "vginfo:109"        "width=24 height=32"

section "phases"
assert_contains "phase:title-on-fresh-interactive" "setphase:title phase" "phase=title"
assert_contains "phase:menu-nav-state"             "setphase:menu phase"   "phase=menu"
# Title attract cycle: TITLE → CREDITS → HIGHSCORES → loop. Timer must
# wrap at cycle_total (35s ≈ 1225 ticks) so the cycle runs forever.
# wait:1400 = 40s, expect timer ≈ 5s into the second cycle.
assert_contains "title:attract-cycle-stays-in-title" \
    "setphase:title wait:1400 phase" \
    "phase=title"
assert_regex "title:attract-cycle-timer-wraps" \
    "setphase:title wait:1400 phase" \
    "timer= +[0-9]\\.[0-9]+ "

section "bosses / ghosts"
# E1M9 is level 8 (0-indexed). It has Hans Grösse at tile (34, 14).
assert_contains "boss:hans-spawns-on-e1m9" \
    "setlevel:8 enemies" \
    "boss=1 ghost=0"
assert_contains "boss:hans-hp-1200" \
    "setlevel:8 enemylist" \
    "kind=hans state=stand dir=6 hp=1200"
# E3M10 (level 29) is the Pacman-homage secret — all four ghosts spawn.
assert_contains "ghost:four-ghosts-on-pacman-level" \
    "setlevel:29 enemies" \
    "ghost=4"
assert_contains "ghost:blinky-is-present" \
    "setlevel:29 enemylist" \
    "kind=blinky state=chase"
# Every boss tile spawns the right kind on its level.
# E2M9 = level 18 (Dr. Schabbs). E3M9 = level 28 (Hitler).
# E4M9 = level 38 (Giftmacher). E5M9 = level 48 (Gretel).
# E6M9 = level 58 (Fat Face).
assert_contains "boss:schabbs-on-e2m9"   "setlevel:18 enemylist" "kind=schabbs"
# E3M9 boss tile now spawns Mecha Hitler directly; Real Hitler only
# appears via the death-transform inside enemies.ai.
assert_contains "boss:mecha-hitler-on-e3m9" \
    "setlevel:28 enemylist" \
    "kind=mecha_hitler state=stand dir=6 hp=1200"
# Killing the mech leaves its slot occupied by a fresh Real Hitler.
# The mech plays 3 die-frames × 0.18s ≈ 0.54s before morphing, so wait
# 25 ticks (~0.71s) before checking. Real Hitler's hard-tier HP is 900
# per the original's morph table.
assert_regex "boss:mecha-morphs-to-real-hitler-on-kill" \
    "setlevel:28 killenemy:2 wait:25 enemylist" \
    'kind=hitler state=chase dir=[0-9]+ hp=900'
assert_contains "boss:giftmacher-on-e4m9" "setlevel:38 enemylist" "kind=gift"
assert_contains "boss:gretel-on-e5m9"    "setlevel:48 enemylist" "kind=gretel"
# Bosses spawn with the original's fixed facing: Hans / Schabbs / Fat /
# Mecha face south (dir=6), Gretel / Giftmacher / Fake Hitler face north
# (dir=2). The facing is the sight half-plane, so it gates their wake-up.
assert_contains "boss:gretel-faces-north" "setlevel:48 enemylist" "kind=gretel state=stand dir=2"
assert_contains "boss:fat-face-on-e6m9"  "setlevel:58 enemylist" "kind=fat"
# killenemy:N runs damage_enemy with overkill damage; verifies that a
# boss kill no longer immediately ends the level (the original game
# requires the player to walk onto the exit-tile behind the gold-key
# door first). Boss enters es_die, world keeps ticking, phase stays
# playing, gold key drops in the corpse tile.
assert_contains "boss:kill-doesnt-end-level" \
    "setlevel:8 killenemy:0 wait:30 phase" \
    "phase=playing"
assert_contains "boss:kill-completes-die-animation" \
    "setlevel:8 killenemy:0 wait:30 enemylist" \
    "kind=hans state=dead"
# Bosses spawn ambush-flagged with a fixed facing in the original (Hans faces
# south, toward this door). With a closed door between the player and Hans,
# approaching quietly must leave him asleep; opening the door gives him LOS
# and he wakes + shoots.
assert_contains "boss:hans-stays-asleep-behind-closed-door" \
    "setlevel:8 goto:34,16 wait:200 enemylist" \
    "kind=hans state=stand"
assert_contains "boss:hans-wakes-when-door-opens" \
    "setlevel:8 goto:34,16 space wait:35 enemylist" \
    "kind=hans state=shoot"
# E1M9's three exit-tile markers (plane-1 tile 99) sit at y=7 behind the
# gold-key door; stepping onto one fires the BJ-victory cutscene
# directly without the elevator-wait freeze.
assert_contains "exittile:e1m9-has-three-exit-tiles" \
    "setlevel:8 exittiles" \
    "exittiles: count=3"
assert_contains "exittile:walking-onto-it-fires-bj-victory" \
    "setlevel:8 goto:34,8 fwd:50 phase" \
    "phase=bj_victory"
# Boss kill before the exit-tile walk: boss is fully `dead` (final pose)
# by the time the cutscene starts, even when the kill happens just
# before stepping onto the tile — update_dying_enemies pumps the die
# frames during the cutscene so the corpse doesn't freeze on frame 1.
assert_contains "exittile:bj-cutscene-corpse-finishes-dying" \
    "setlevel:8 killenemy:0 goto:34,8 fwd:50 wait:60 enemylist" \
    "kind=hans state=dead"
# The four death-cam bosses (Schabbs / Gift / Fat / real Hitler) end the
# episode via the original's death-cam sequence: hold on final death frame,
# fizzle to black, taunt card, teleport camera, fizzle in, replay death
# animation, drop into the intermission tally. Hans and Gretel are the
# two exceptions — they still use the gold-key + exit-tile flow.
assert_contains "deathcam:schabbs-enters-death-cam-on-kill" \
    "setlevel:18 killenemy:0 phase" \
    "phase=death_cam"
assert_contains "deathcam:giftmacher-enters-death-cam-on-kill" \
    "setlevel:38 killenemy:0 phase" \
    "phase=death_cam"
assert_contains "deathcam:fat-enters-death-cam-on-kill" \
    "setlevel:58 killenemy:8 phase" \
    "phase=death_cam"
assert_contains "deathcam:hitler-enters-death-cam-on-kill" \
    "setlevel:28 killenemy:2 wait:25 killenemy:2 phase" \
    "phase=death_cam"
# Hans and Gretel do NOT enter gp_death_cam — their death flow still
# routes through the gold-key drop + exit-tile walk → gp_bj_victory.
assert_contains "deathcam:hans-does-not-enter-death-cam" \
    "setlevel:8 killenemy:0 wait:30 phase" \
    "phase=playing"
# After the full cutscene (pre_fade + fade_out + taunt + fade_in +
# pre_replay + replay_anim + replay_hold ≈ 12s) we hand off straight
# to the episode-end Victory screen — the original skips the level tally
# entirely for boss kills, so death-cam → episode_end
# without an intermission stop.
assert_contains "deathcam:auto-advances-to-episode-end" \
    "setlevel:18 killenemy:0 wait:620 phase" \
    "phase=episode_end"
# The death scream fires a second time when the replay animation starts
# (matches the original: re-entering the die-cascade plays the death scream
# again). At wait:330 we're just past the pre_replay beat so Schabbs's
# death cry should be audible — sound 24 is MEINGOTTSND ("Mein Gott!").
assert_contains "deathcam:death-scream-replays-on-replay-anim" \
    "setlevel:18 killenemy:0 wait:330 digi_slots" \
    "sound=24"
# The `advance` test command dismisses the death-cam early, same way a
# space press would end the taunt card and (after the rest of the
# cutscene) land on the episode-end Victory screen.
assert_contains "deathcam:advance-skips-to-episode-end" \
    "setlevel:18 killenemy:0 advance phase" \
    "phase=episode_end"
# Hans still drops a gold key — walking onto his tile after the kill
# picks it up. Preserves the gold-key + exit-tile flow on E1M9.
assert_contains "deathcam:hans-still-drops-gold-key" \
    "setlevel:8 killenemy:0 goto:33,14 turnr:90 wait:1 state" \
    "gold=1"
# render_sprite must compute the SPR_DEATHCAM destination rect in
# dbuf-cell units (screen_w grid), not fb-cell units. A previous
# regression mixed those coordinate spaces, which shrank the sprite to
# 160 dbuf-cols (instead of view_render_h) and centered it in fb_w
# (instead of screen_w), making the flashing "DEATH CAM" label appear
# small + squished in the top-left of the viewport instead of
# full-size and centered. Test mode runs at scale=2/fb_w=320, so
# screen_w=640 and view_render_h=320 — the correct centered + square
# layout is dx=160 dy=0 dw=320 dh=320. Bug-shape values were dx=80
# dw=160.
assert_contains "deathcam:sprite-layout-uses-dbuf-coords" \
    "dcsprite" \
    "dcsprite dx=160 dy=0 dw=320 dh=320"

section "enemy projectiles"
# Fake Hitler on E3M9 walks up the corridor to the player and opens up
# from the one-tile stand-off on tick 287. The first flame is still
# mid-flight the tick after, before it has reached the player — verifies
# that the boss actually spawns visible dodgeable projectiles instead of
# hitscanning.
assert_regex "proj:fake-hitler-flame-in-flight" \
    "setlevel:28 goto:25,57 wait:288 projectiles" \
    "proj\[[0-9]+\] fire"
# The flame's pace: it steps only when its 6-tic frame rolls, by one
# reference frame's worth of travel (one tic: 0x1200 units = 0.0703
# tile), whatever the real frame length — the rule is frame-rate
# dependent in the original and we pin it at its ideal-machine pace. A
# fresh flame gets a one-tic first frame, so by the tick after launch
# it has rolled exactly once and sits 0.0703 west of the muzzle at
# 26.5; it then holds there until the 6-tic frame is up (checked at
# wait:289, two ticks after launch: same position), steps again at 290
# and 293, and lands on the player at 296.
assert_contains "proj:flame-steps-once-per-frame" \
    "setlevel:28 goto:25,57 wait:289 projectiles" \
    "proj[0] fire pos(26.430,57.500)"
assert_contains "proj:flame-second-step-a-frame-later" \
    "setlevel:28 goto:25,57 wait:293 projectiles" \
    "proj[0] fire pos(26.289,57.500)"
# Standing one tile north of Schabbs gives a clean LOS with no flanking
# mutants in fire range. The needle bosses roll a flat, range-independent
# chance to attack each tick (no point-blank certainty — that's a hitscan
# rule), so with the seeded RNG Schabbs commits on tick 27; his first
# shoot pose is a 30-tic windup (no throw), then a 10-tic throw pose
# whose action fires as it ends — tick 47. One tile out, the needle
# connects on the very next tick, so 47 is the one tick it's in flight;
# by 48 health has dropped by at least 20 (needle rolls 20-51). The
# health regexes are anchored on the trailing space so `health=100`
# can't satisfy them via its first two digits.
assert_contains "proj:schabbs-needle-in-flight" \
    "setlevel:18 goto:32,21 wait:38 projectiles" \
    "needle"
assert_regex "proj:schabbs-needle-damages-player" \
    "setlevel:18 goto:31,17 wait:48 state" \
    "health=([0-7][0-9]|80) "
# Giftmacher on E4M9 at (27,18) fires rockets at the player one tile south;
# one rocket hit alone drops the player by 30-61 HP. Rocket damage is
# distinctive enough that we check the value clearly fell below 70.
# The rocket is a rotating sprite: one flying straight at the player shows
# its nose-on view (rot=0 — the view relative to the one it would show from
# directly behind).
assert_contains "proj:rocket-flying-at-player-shows-nose" \
    "setlevel:38 goto:27,19 wait:78 projectiles" \
    "rocket pos(27.500,18.031) ang=4.712 frame=0 rot=0"
assert_regex "proj:giftmacher-rocket-damages-player" \
    "setlevel:38 goto:27,19 wait:60 state" \
    "health=([0-6][0-9]|70) "
# Fat Face on E6M9 also spawns rockets from the same projectile-throw
# path; mostly a coverage check that setlevel:58 reaches the right map.
assert_contains "proj:fat-face-spawns-rockets" \
    "setlevel:58 enemylist" \
    "kind=fat state=stand"
# "Can I Play Daddy" (baby) quarters incoming damage in the original's
# player-damage routine. Same Giftmacher rocket hit that drops the player below 70
# HP on hard leaves them at 88 HP on baby — proof of the >>2 scaling
# under the seeded PCG stream.
assert_contains "proj:baby-difficulty-quarters-rocket-damage" \
    "--difficulty=0 setlevel:38 goto:27,19 wait:60 state" \
    "health=87"

section "cli flags"
# --level=N drops the player straight onto level N in playing phase — the
# interactive shortcut for jumping to a specific boss fight. Scans run
# through the same "$BIN --test $ARGS" harness (so --level is placed
# after --test), but `main` scans all args so order doesn't matter.
assert_contains "cli:level-flag-jumps-to-level-8" \
    "--level=8 state" \
    "level=8"
# --difficulty=0 (baby) flips mutant HP to the baby-tier 45 (vs 65 default).
assert_contains "cli:difficulty-flag-lowers-mutant-hp" \
    "--difficulty=0 setlevel:18 enemylist" \
    "kind=mutant state=stand dir=6 hp=45"
# --near-boss on E1M9 teleports to an open tile adjacent to Hans Grosse
# (tile 34,14). Expect pos y within 2 tiles of the boss, facing north.
assert_contains "cli:near-boss-teleports-to-hans-on-e1m9" \
    "--level=8 --near-boss state" \
    "pos=( 34.5000,  16.5000) dir=(  0.0000,  -1.0000)"
# --near-boss on a map without a boss (E1M1) is a no-op, leaving the
# player at the designed spawn.
assert_contains "cli:near-boss-no-op-without-boss" \
    "--level=0 --near-boss state" \
    "pos=( 29.5000,  57.5000)"
# setphase:soundmenu lands in the SOUND submenu. The submenu itself has
# no stdout dump, but the phase command confirms menu state.
assert_contains "cli:setphase-soundmenu" \
    "setphase:soundmenu phase" \
    "phase=menu"
# setphase:pg13 enters the parental-advisory splash. The phase command
# confirms routing.
assert_contains "cli:setphase-pg13" \
    "setphase:pg13 phase" \
    "phase=pg13"
# PG-13 splash auto-advances to the title screen after pg13_screen.auto_
# advance_time seconds (~6 s). `wait:` ticks at 35Hz, so 245 ticks = 7 s.
assert_contains "cli:pg13-auto-advances-to-title" \
    "setphase:pg13 wait:245 phase" \
    "phase=title"

section "cheats"
# MLI chord: full health / 99 ammo / both keys / gatling, score zeroed.
assert_contains "cheat:mli-full-ammo" \
    "mli state" \
    "ammo=99"
assert_contains "cheat:mli-gatling" \
    "mli state" \
    "weapon=3 best=3"
assert_contains "cheat:mli-gives-both-keys" \
    "mli state" \
    "gold=1 silver=1"
assert_contains "cheat:mli-zeros-score" \
    "goto:6,14 wait:1 mli state" \
    "score=0"
# BAT chord is flavor-only: gameplay state unchanged.
# IDDQD god-mode toggle: flips an in-game flag; while on, damage_player
# is a no-op so projectile / hitscan damage is silently swallowed.
assert_contains "cheat:iddqd-flips-god-mode-on" \
    "iddqd state" \
    "god=1"
assert_contains "cheat:iddqd-toggles-off" \
    "iddqd iddqd state" \
    "god=0"
assert_contains "cheat:iddqd-restores-health-on-activation" \
    "sethp:5 iddqd state" \
    "health=100"
# Schabbs needle scenario from the projectiles section: at wait:20 the
# needle has connected and HP is normally <= 80. With god mode armed
# beforehand the hit is silently absorbed.
assert_contains "cheat:iddqd-blocks-projectile-damage" \
    "setlevel:18 iddqd goto:31,17 wait:25 state" \
    "health=100"
assert_contains "cheat:bat-leaves-health-unchanged" \
    "bat state" \
    "health=100 ammo=8"
# IDKFA toggle: grants all keys + chain gun + 99 ammo, latches ammo
# non-depletion + score lock. Toggling again clears the latch but
# leaves the gifted inventory in place (no "ungiving" on toggle off).
assert_contains "cheat:idkfa-gives-everything" \
    "idkfa state" \
    "weapon=3 best=3"
assert_contains "cheat:idkfa-flips-mode-on" \
    "idkfa state" \
    "idkfa=1"
assert_contains "cheat:idkfa-toggles-off" \
    "idkfa idkfa state" \
    "idkfa=0"
assert_contains "cheat:idkfa-gives-both-keys" \
    "idkfa state" \
    "gold=1 silver=1"
assert_contains "cheat:idkfa-full-ammo" \
    "idkfa state" \
    "ammo=99"
# Ammo stays at 99 across repeated fires while IDKFA latched.
assert_contains "cheat:idkfa-ammo-non-depleting" \
    "idkfa fire fire fire fire fire state" \
    "ammo=99"
# Score lock: cross pickup would normally add 100. With IDKFA on, the
# cross is consumed but the score stays at 0.
assert_contains "cheat:idkfa-locks-score-on-pickup" \
    "idkfa goto:6,14 wait:1 state" \
    "score=0"

# TAB+E on a boss floor takes the original's odd route: the elevator path
# pays the bonus-floor tally (flat 15000, no ratios) and the floor bump
# lands on the secret floor.
assert_contains "cheat:tab-e-on-boss-floor-pays-bonus-tally" \
    "setlevel:8 tabe wait:2 phase state" \
    "score=15000"
assert_contains "cheat:tab-e-on-boss-floor-enters-intermission" \
    "setlevel:8 tabe wait:2 phase" \
    "phase=intermission"
assert_contains "cheat:tab-e-on-boss-floor-lands-on-secret-floor" \
    "setlevel:8 tabe wait:2 advance state" \
    "level=9"
# Damage flash: the points taken feed a tic counter that drains one per
# tic — 25 points is a 25-tic flash, 15 left after five ticks — and god
# mode takes the flash without the damage.
assert_contains "flash:damage-feeds-the-counter" \
    "hurt:25 state" \
    "health=75 ammo=8 score=0 lives=3 level=0 weapon=1 best=1 flash=25"
assert_contains "flash:counter-drains-one-per-tic" \
    "hurt:25 wait:5 state" \
    "flash=15"
assert_contains "flash:god-mode-still-flashes" \
    "iddqd hurt:25 state" \
    "health=100 ammo=8 score=0 lives=3 level=0 weapon=1 best=1 flash=25"

section "episode structure"
# Episode jumping via setepisode.
assert_contains "episode:setepisode-0-starts-e1m1" \
    "setepisode:0 state" \
    "level=0"
assert_contains "episode:setepisode-2-starts-e3m1" \
    "setepisode:2 state" \
    "level=20"
# A level jump clears the pending level-transition latches. Without that,
# a script (or an interactive session) that had already latched
# `next_level` bounces straight back into the intermission on the new
# map instead of landing in playing.
assert_contains "episode:setlevel-clears-pending-transition" \
    "tabe setlevel:3 wait:2 phase" \
    "phase=playing"
# Level 8 (boss / finale) of an episode enters the BJ victory cutscene
# instead of the regular intermission. `advance` skips straight to the
# episode-end screen, collapsing what the interactive main loop does via
# the auto-transition + space press.
assert_contains "episode:level-8-enters-bj-victory" \
    "setlevel:8 endepisode wait:2 phase" \
    "phase=bj_victory"
assert_contains "episode:level-8-advance-enters-episode-end" \
    "setlevel:8 endepisode wait:2 advance phase" \
    "phase=episode_end"
# BJ cutscene auto-advances to episode_end after the 6-tile run + jump +
# final hold (~4.5 seconds, so wait:180 is comfortably past the end).
assert_contains "episode:bj-victory-auto-advances" \
    "setlevel:8 endepisode wait:200 phase" \
    "phase=episode_end"
# Advance from episode_end enters the per-episode endart article
# (matches the OG flow: Victory() embeds EndText() before returning).
assert_contains "episode:episode-end-advance-enters-endart" \
    "setlevel:8 endepisode wait:2 advance advance phase" \
    "phase=endart"
# Advancing past the article enters the high-scores screen (matches
# the OG's Victory() → CheckHighScore call). One more advance returns
# to the main menu — the original returns from a won episode back
# to the control panel, with no auto-advance to the next episode.
assert_contains "episode:endart-advance-enters-high-scores" \
    "setlevel:8 endepisode wait:2 advance advance advance phase" \
    "phase=high_scores"
assert_contains "episode:high-scores-advance-returns-to-title" \
    "setlevel:8 endepisode wait:2 advance advance advance advance phase" \
    "phase=title"
# Level 9 (secret) advance routes back to elevator_back_to[ep]. For
# ep=0 that's level 1 (E1M2).
assert_contains "episode:secret-level-routes-back" \
    "setlevel:9 tabe wait:2 advance state" \
    "level=1"
# Episode 6 end → endart → main menu. The OG WL6 has no special
# all-six-cleared screen; episode 6 ends the same way every other
# episode does.
assert_contains "episode:last-episode-end-enters-endart" \
    "setlevel:58 endepisode wait:2 advance advance phase" \
    "phase=endart"
assert_contains "episode:last-episode-endart-enters-high-scores" \
    "setlevel:58 endepisode wait:2 advance advance advance phase" \
    "phase=high_scores"

section "endart (per-episode story pages)"
# Each WL6 ENDART chunk has multiple pages. The parser's `count_pages`
# walks the article markup; we sanity-check by entering the article
# for episode 1 and asserting on the page count it found.
assert_contains "endart:e1-has-2-pages" \
    "setlevel:0 setphase:endart endart_state" \
    "endart page=1 of 2"
assert_contains "endart:e3-has-2-pages" \
    "setlevel:20 setphase:endart endart_state" \
    "endart page=1 of 2"
assert_contains "endart:e6-has-2-pages" \
    "setlevel:50 setphase:endart endart_state" \
    "endart page=1 of 2"
# Stepping forward through pages and pressing forward past the last
# page is a no-op — only Esc (`endartexit`) leaves the article, faithful
# to the OG ShowArticle loop's `do { ... } while (LastScan != sc_Escape)`.
assert_contains "endart:next-page-advances" \
    "setlevel:8 setphase:endart endartnext endart_state" \
    "endart page=2 of 2"
assert_contains "endart:past-last-is-noop" \
    "setlevel:8 setphase:endart endartnext endartnext endart_state" \
    "endart page=2 of 2"
assert_contains "endart:past-last-stays-in-endart" \
    "setlevel:8 setphase:endart endartnext endartnext phase" \
    "phase=endart"
assert_contains "endart:exit-returns-to-menu" \
    "setlevel:8 setphase:endart endartexit phase" \
    "phase=menu"
# The phase command exposes the new `endart` phase string.
assert_contains "endart:phase-name" \
    "setphase:endart phase" \
    "phase=endart"
# Music continues with URAHERO across episode_end → endart so the
# transition doesn't restart the player.
assert_contains "endart:keeps-urahero" \
    "setphase:endart music" \
    "audiot offset=24"

section "audio mixer"
# Same-sound dedup: rapid retriggers of the same digi sound should share a
# single mix slot rather than fan out across all four (which used to
# stack DONOTHINGSND-style spam, overwhelm the SDL queue, and disconnect
# the music stream on PulseAudio). 5 pistol shots — all sound=5 — should
# only occupy one slot. The chain gun held for 14 ticks fires three
# rounds 6 tics apart — all sound=6.
assert_contains "audio:digi-dedup-rapid-fire" \
    "setweapon:3 setammo:50 hold_fire:14 digi_slots" \
    "slot 0: playing=1 sound=6"
assert_contains "audio:digi-dedup-no-stacking" \
    "setweapon:3 setammo:50 hold_fire:14 digi_slots" \
    "slot 2: playing=0 sound=-1"

section "music routing"
# Phase-driven music swap: each between-game / between-screen state plays
# its wolf3d-original track instead of whatever per-level song was last
# loaded. Asserting the chunk number is enough — the audio path itself
# isn't exercised in headless mode.
# INTROSONG (NAZI_NOR) plays continuously through the PG-13 splash and
# the title page; MENUSONG (WONDERIN) starts when the player enters the
# main menu. The two intro phases share the chunk so the swap logic
# no-ops on the transition.
assert_contains "music:pg13-plays-nazi-nor"       "setphase:pg13 music"       "audiot offset=7"
assert_contains "music:title-plays-nazi-nor"      "setphase:title music"      "audiot offset=7"
assert_contains "music:menu-plays-wonderin"       "setphase:menu music"       "audiot offset=14"
assert_contains "music:gameplay-uses-songs-table" "music"                     "audiot offset=3"
assert_contains "music:intermission-plays-endlevel" \
    "setlevel:0 tabe wait:2 music" \
    "audiot offset=16"
# Boss-map intermission is replaced by the BJ victory cutscene, which
# shares the episode-end URAHERO track.
assert_contains "music:bj-victory-plays-urahero" \
    "setlevel:8 endepisode wait:2 music" \
    "audiot offset=24"
assert_contains "music:episode-end-plays-urahero" \
    "setlevel:8 endepisode wait:2 advance music" \
    "audiot offset=24"
# URAHERO continues into the endart article so the ack→article
# transition doesn't restart the player.
assert_contains "music:endart-keeps-urahero" \
    "setlevel:8 endepisode wait:2 advance advance music" \
    "audiot offset=24"

section "save / load"
# Fresh slot state: WOLF_FC_HOME points at a per-run temp dir (see top of
# this file), so the slot directory starts empty without touching the real
# ~/.wolf-fc/saves.

# listsaves reports empty slots on a fresh directory.
assert_contains "save:listsaves-empty" \
    "listsaves" \
    "slot 0: EMPTY"
# Save to slot 4, load it back — round-trip state preservation. Using an
# exact pos with enough resolution that any off-by-one in the float parser
# would miss: fwd:30 lands clamped against the door at a non-trivial fraction.
assert_contains "save:position-round-trips" \
    "fwd:30 save:4 load:4 state" \
    "pos=( 31.5828,  57.5000)"
# The ever-drawn flag is field 19 of the enemy line. Save mid-chase with the
# door still open, load, and let the door shut: a guard reloaded as active
# would keep coming; the faithful one freezes at the same tile as above.
assert_contains "save:active-flag-round-trips" \
    "iddqd goto:42,33 killenemy:19 space wait:5 turnl:180 setammo:50 fire wait:100 save:4 load:4 wait:300 enemylist" \
    "[30] (47,39) kind=guard state=chase dir=2 hp=25 area=4 vis=0 act=0"
assert_contains "save:ammo-round-trips" \
    "fwd:30 turnl:30 fire fwd:5 save:4 load:4 state" \
    "ammo=7"
# The attack cycle: a pistol shot lands 12 tics after the press, one per
# press no matter how long the key is held; the machine gun repeats every
# 12 tics while held and the chain gun every 6.
assert_contains "weapon:shot-lands-on-sixth-tick" \
    "setammo:50 fire wait:5 state" \
    "ammo=49"
assert_contains "weapon:no-shot-before-sixth-tick" \
    "setammo:50 fire wait:4 state" \
    "ammo=50"
assert_contains "weapon:pistol-held-fires-once" \
    "setammo:50 hold_fire:30 state" \
    "ammo=49"
assert_contains "weapon:press-mid-cycle-is-dropped" \
    "setammo:50 fire fire fire fire fire wait:10 state" \
    "ammo=49"
assert_contains "weapon:machine-gun-repeats-while-held" \
    "setweapon:2 setammo:50 hold_fire:14 state" \
    "ammo=48"
assert_contains "weapon:machine-gun-single-tap" \
    "setweapon:2 setammo:50 fire wait:13 state" \
    "ammo=49"
assert_contains "weapon:chain-gun-repeats-while-held" \
    "setweapon:3 setammo:50 hold_fire:14 state" \
    "ammo=47"
assert_contains "weapon:cycle-end-returns-to-chosen-weapon" \
    "setweapon:3 setammo:50 fire wait:20 state" \
    "weapon=3"
# level_num round-trips through save/load even across game mode resets.
assert_contains "save:level-round-trips" \
    "setlevel:5 fwd:3 save:4 load:4 state" \
    "level=5"
# counter totals propagate from level rebuild on load (so the totals line
# matches the level we landed on, not the level we were on before load).
assert_contains "save:counters-level-specific-totals" \
    "setlevel:2 save:5 setlevel:0 load:5 counters" \
    "kills=0/73 secrets=0/10 treasures=0/66"
# Loading an empty slot is a no-op returning failure — state stays at
# whatever we had before the load call. The temp WOLF_FC_HOME never gets a
# slot 7 written, so this always exercises the empty path.
assert_contains "save:load-empty-fails" \
    "setlevel:3 fwd:4 load:7 state" \
    "level=3"
# listsaves reports occupied slots with their saved level label. Using
# setlevel:0 before save:6 pins the label to E1M1 regardless of whether
# earlier round-trip tests moved the level.
assert_contains "save:listsaves-occupied" \
    "setlevel:0 save:6 listsaves" \
    "slot 6: E1M1"
# PRNG state round-trips. Both sequences below kill the guard at (28,62) with
# three pistol shots; the first interleaves a save/load between shots 1 and 2.
# Score=100 in both cases demonstrates that the save/load preserves the PCG
# stream position — without the rng line (or with a broken reload) the
# post-load shots would roll different damage and the guard's death state
# would differ. Identical scores prove the round-trip.
assert_contains "save:rng-state-round-trips" \
    "goto:30,62 turnr:180 setammo:50 fire wait:15 save:4 load:4 fire wait:15 fire state" \
    "score=100"
# `oldscore` (the OG-style start-of-level rewind anchor) round-trips
# through the save file. Killing one guard bumps score to 100 mid-life
# while oldscore stays at 0 (the score on level entry); after save +
# load, dying should rewind to that loaded oldscore=0.
assert_contains "save:oldscore-rewinds-after-load" \
    "killenemy:0 wait:80 save:5 load:5 kill wait:80 state" \
    "score=0 lives=2"
# A loaded game IS an active game: `has_active_game` gates the main menu's
# SAVE GAME row and makes Esc / row 7 read "BACK TO GAME" instead of
# "BACK TO DEMO". It starts false on a fresh launch and is cleared on
# game over, so without the load path setting it the player would resume
# a loaded game whose menu still bounced them to the title screen.
assert_contains "save:load-marks-game-active" \
    "save:0 kill wait:100 kill wait:100 kill wait:100 kill wait:100 load:0 phase" \
    "phase=playing timer= 0.000 lives=3 active=1"
# The per-episode running totals (the episode-end averages) live in the
# save file, as they do in the original. Finishing level 1
# with 3 of 73 kills records kr=4 into the totals; a second finished level
# halves the average, and loading the slot must restore the one-level
# figure rather than leaving the live session's.
assert_contains "save:episode-totals-round-trip" \
    "killenemy:0 killenemy:1 killenemy:2 wait:60 tabe wait:2 advance save:0 setepisode:3 tabe wait:2 advance load:0 epstats" \
    "epslot 0: kr=8 sr=0 tr=0 time=1"
# The victory screen averages over a fixed eight floors, whatever was
# played (the original's fixed-size table): one floor at 100% reads 12.
assert_contains "intermission:averages-divide-by-eight" \
    "setlevel:0 setdifficulty:0 $KILL_ALL_E1M1 wait:60 tabe wait:2 advance epstats" \
    "epstats: levels=1 time=1 kr=12"

section "config / preferences"
# Default prefs (no config file): toggles ON, mommy_mode Off (0), shadow_depth 55.
# WOLF_FC_HOME is per-test fresh, so on a clean run no config has been written.
assert_contains "config:defaults-music-on"        "prefs"   "music=1"
assert_contains "config:defaults-sfx-on"          "prefs"   "sfx=1"
assert_contains "config:defaults-mommy-mode-off"  "prefs"   "mommy_mode=0"
assert_contains "config:defaults-shadow-default"  "prefs"   "shadow_depth=0"
# Config file pre-seeded by the harness: the binary should pick it up and
# the first `prefs` dump should reflect it.
mkdir -p "$WOLF_FC_TEST_HOME"
printf 'WLFC_CONFIG 1\nmusic 0\nsfx 0\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:loads-music-off"          "prefs"   "music=0"
assert_contains "config:loads-sfx-off"            "prefs"   "sfx=0"
# Mixed prefs round-trip cleanly.
printf 'WLFC_CONFIG 1\nmusic 1\nsfx 0\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:mixed-music-on"           "prefs"   "music=1"
assert_contains "config:mixed-sfx-off"            "prefs"   "sfx=0"
# Options-section prefs round-trip too: a config with mommy_mode=2 +
# shadow_depth=80 should be reflected on the next launch.
printf 'WLFC_CONFIG 1\nmusic 1\nsfx 1\nmommy_mode 2\nshadow_depth 80\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:loads-mommy-mode-gore"    "prefs"   "mommy_mode=2"
assert_contains "config:loads-shadow-80"          "prefs"   "shadow_depth=80"
# Every one of the four Mommy Mode values survives a round-trip.
printf 'WLFC_CONFIG 1\nmommy_mode 3\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:loads-mommy-mode-both"    "prefs"   "mommy_mode=3"
# Pre-split configs wrote a 0/1 boolean. A stale 1 is repurposed as
# `dogs` rather than rejected, so an old config never crashes or
# resets the rest of the file.
printf 'WLFC_CONFIG 1\nmommy_mode 1\nshadow_depth 80\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:legacy-mommy-mode-becomes-dogs" "prefs" "mommy_mode=1"
assert_contains "config:legacy-mommy-mode-keeps-rest"   "prefs" "shadow_depth=80"
# Out-of-range Mommy Mode values clamp to Off.
printf 'WLFC_CONFIG 1\nmommy_mode 9\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:mommy-mode-clamps-high"   "prefs"   "mommy_mode=0"
printf 'WLFC_CONFIG 1\nmommy_mode -3\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:mommy-mode-clamps-low"    "prefs"   "mommy_mode=0"
# Out-of-range shadow_depth is clamped to 0..100 on load.
printf 'WLFC_CONFIG 1\nshadow_depth 500\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:shadow-clamps-high"       "prefs"   "shadow_depth=100"
printf 'WLFC_CONFIG 1\nshadow_depth -50\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:shadow-clamps-low"        "prefs"   "shadow_depth=0"
# Speed-multiplier sliders default to 100% when no config is present.
rm -f "$WOLF_FC_TEST_HOME/config"
assert_contains "config:defaults-bj-speed"        "prefs"   "bj_speed_pct=100"
assert_contains "config:defaults-enemy-speed"     "prefs"   "enemy_speed_pct=100"
# Mid-range values round-trip exactly.
printf 'WLFC_CONFIG 1\nbj_speed_pct 150\nenemy_speed_pct 60\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:loads-bj-speed-150"       "prefs"   "bj_speed_pct=150"
assert_contains "config:loads-enemy-speed-60"     "prefs"   "enemy_speed_pct=60"
# Out-of-range speed values clamp to 20..200.
printf 'WLFC_CONFIG 1\nbj_speed_pct 500\nenemy_speed_pct 1\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:bj-speed-clamps-high"     "prefs"   "bj_speed_pct=200"
assert_contains "config:enemy-speed-clamps-low"   "prefs"   "enemy_speed_pct=20"
# Bare CLI --mommy-mode still means "everything" (3 = Both), even if
# the config says Off.
printf 'WLFC_CONFIG 1\nmommy_mode 0\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:cli-mommy-mode-overrides" "--mommy-mode prefs"  "mommy_mode=3"
# --mommy-mode=MODE pins a specific arm over the config.
printf 'WLFC_CONFIG 1\nmommy_mode 3\n' > "$WOLF_FC_TEST_HOME/config"
assert_contains "config:cli-mommy-mode-dogs"      "--mommy-mode=dogs prefs"  "mommy_mode=1"
assert_contains "config:cli-mommy-mode-gore"      "--mommy-mode=gore prefs"  "mommy_mode=2"
assert_contains "config:cli-mommy-mode-off"       "--mommy-mode=off prefs"   "mommy_mode=0"
# Reset config so subsequent runs of this script start clean.
rm -f "$WOLF_FC_TEST_HOME/config"

# setphase:optionsmenu lands in the OPTIONS submenu.
assert_contains "cli:setphase-optionsmenu" \
    "setphase:optionsmenu phase" \
    "phase=menu"

section "mommy mode"
# spawn_enemies skips every dog when the dogs arm is set. Level 1 has
# 10 dogs in the WL6 data; with --mommy-mode the dog count is zero.
assert_contains "mommy:dogs-removed-on-level-1" \
    "--mommy-mode setlevel:1 enemylist" \
    "kind=guard"
assert_not_contains "mommy:no-dogs-spawned-with-mommy-mode" \
    "--mommy-mode setlevel:1 enemylist" \
    "kind=dog"
# The dogs arm on its own also clears them.
assert_not_contains "mommy:dogs-arm-removes-dogs" \
    "--mommy-mode=dogs setlevel:1 enemylist" \
    "kind=dog"
# ...and the gore arm on its own leaves them alone — the two effects
# are independent, not a severity ladder.
assert_contains "mommy:gore-arm-keeps-dogs" \
    "--mommy-mode=gore setlevel:1 enemylist" \
    "kind=dog"
# Sanity check the default branch: without --mommy-mode level 1
# spawns its dogs.
assert_contains "mommy:dogs-spawn-without-mommy-mode" \
    "setlevel:1 enemylist" \
    "kind=dog"
# Gore decorations (blood puddles, bones, gib piles, the hanged man,
# the caged skeleton) are filtered out of the static-sprite list by the
# gore arm. Level 1 carries 28 of them; the dogs arm leaves them all.
assert_contains "mommy:statics-gore-present-by-default" \
    "setlevel:1 statics" \
    "gore=28"
assert_contains "mommy:statics-gore-filtered" \
    "--mommy-mode=gore setlevel:1 statics" \
    "gore=0"
assert_contains "mommy:statics-gore-kept-by-dogs-arm" \
    "--mommy-mode=dogs setlevel:1 statics" \
    "gore=28"
# The filter drops the hanged man (a blocker) but keeps the caged
# skeleton as an empty cage, so level 3's blocker count is unchanged
# while its sprite count falls.
assert_contains "mommy:statics-blockers-survive-swap" \
    "--mommy-mode=gore setlevel:3 statics" \
    "blocking=53"
# The gibs pickups are gore too — gone from the pickup inventory on a
# map that has them (E1M2), present without the filter.
assert_contains "mommy:gibs-present-by-default" \
    "setlevel:1 pickups" \
    "kind=gibs"
assert_not_contains "mommy:gibs-filtered-by-gore-arm" \
    "--mommy-mode=gore setlevel:1 pickups" \
    "kind=gibs"
# Fade-on-death timing. Guard's natural die animation finishes around
# tick 23 (3 die_frames × 15/70 = 0.64s at dt=1/35), so without
# mommy-mode `wait:10` still shows state=die. With the gore arm the
# fade is the same duration ballpark — mid-fade at wait:10, fully
# faded (state=dead) by wait:30 (0.86s, past mommy_fade_duration=0.7).
assert_contains "mommy:enemy-fading-mid-death" \
    "--mommy-mode killenemy:0 wait:10 enemylist" \
    "state=die"
assert_contains "mommy:enemy-dead-after-fade" \
    "--mommy-mode killenemy:0 wait:30 enemylist" \
    "state=dead"
# The fade rides on the gore arm alone — the dogs arm leaves the
# original die_frames animation in place.
assert_contains "mommy:gore-arm-fades-death" \
    "--mommy-mode=gore killenemy:0 wait:30 enemylist" \
    "state=dead"

section "high scores"
# Wrap assertions so each test starts from a clean defaults table —
# `hs_qualify` persists to disk during the in-process flow, so without
# this every successive assertion would inherit the previous one's
# inserted row(s) when the next process loads the file at startup.
hs_assert() {
    rm -f "$WOLF_FC_TEST_HOME/highscores"
    assert_contains "$@"
}
# A clean run loads id Software's defaults — same names + 10000 score
# the original game shipped with.
hs_assert "hs:defaults-id-software-row0" "hs_state" \
    "score[0] 10000 L1 E1 id software-'92"
hs_assert "hs:defaults-jay-wilbur-row6"  "hs_state" \
    "score[6] 10000 L1 E1 Jay Wilbur"
# A score that doesn't beat 10000 doesn't qualify, leaves the table
# untouched, and stays out of edit mode.
hs_assert "hs:non-qualifying-stays-out-of-edit" \
    "hs_qualify:5000,3,2 hs_state" \
    "hs edit=0 index=-1"
hs_assert "hs:non-qualifying-leaves-defaults" \
    "hs_qualify:5000,3,2 hs_state" \
    "score[0] 10000 L1 E1 id software-'92"
# Beating the top score inserts at row 0, shifts everyone down,
# kicks Jay Wilbur off the bottom, and arms the inline name editor.
hs_assert "hs:beat-top-inserts-at-row-0" \
    "hs_qualify:50000,5,2 hs_state" \
    "score[0] 50000 L5 E3"
hs_assert "hs:beat-top-shifts-defaults-down" \
    "hs_qualify:50000,5,2 hs_state" \
    "score[1] 10000 L1 E1 id software-'92"
hs_assert "hs:beat-top-arms-editor" \
    "hs_qualify:50000,5,2 hs_state" \
    "hs edit=1 index=0"
# Tie on score with higher completed level qualifies (matches the OG
# CheckHighScore tie-break).
hs_assert "hs:tie-score-higher-level-qualifies" \
    "hs_qualify:10000,2,3 hs_state" \
    "hs edit=1 index=0"
# Tie on both score AND completed loses (the OG's `>` comparison).
hs_assert "hs:tie-score-and-level-loses" \
    "hs_qualify:10000,1,3 hs_state" \
    "hs edit=0 index=-1"
# Typed name is held in the edit buffer until commit; advance commits
# it and routes back to the title.
hs_assert "hs:type-name-shows-in-buffer" \
    "hs_qualify:50000,5,2 hs_name:STEPHEN hs_state" \
    "typed='STEPHEN'"
hs_assert "hs:advance-commits-name" \
    "hs_qualify:50000,5,2 hs_name:STEPHEN advance hs_state" \
    "score[0] 50000 L5 E3 STEPHEN"
hs_assert "hs:advance-after-death-source-routes-to-title" \
    "hs_qualify:50000,5,2 hs_name:STEPHEN advance phase" \
    "phase=title"
# View Scores main-menu entry: enter via setphase:viewscores, advance
# routes back to the menu (NOT the title — the source latch picks the
# right destination).
hs_assert "hs:menu-source-stays-in-menu" \
    "setphase:viewscores phase advance phase" \
    "phase=menu"
# High-scores phase plays ROSTER_MUS — chunk 261 + 23 = 284.
hs_assert "hs:music-roster-mus" \
    "setphase:viewscores music" \
    "music chunk=284"
# Persistence: a committed name + advance writes the file; a fresh
# launch reads it back so the new top entry survives the restart.
rm -f "$WOLF_FC_TEST_HOME/highscores"
"$BIN" --test "hs_qualify:75000,8,4" "hs_name:WOLF FC" advance >/dev/null 2>&1
assert_contains "hs:persists-across-launches" \
    "hs_state" \
    "score[0] 75000 L8 E5 WOLF FC"
# `hs_name` can write any printable-ASCII byte the OG would have
# accepted via US_LineInput's `isprint(c)` filter (lowercase, mixed
# case, punctuation). The interactive keydown path also goes through
# `keysym_to_ascii`, which maps SDL keysym + shift modifier to the
# same byte set; this test covers the storage layer directly.
hs_assert "hs:name-mixed-case-survives-commit" \
    "hs_qualify:50000,5,2 hs_name:Hello! advance hs_state" \
    "score[0] 50000 L5 E3 Hello!"
# Cleanup so subsequent test files start clean.
rm -f "$WOLF_FC_TEST_HOME/highscores"

# ----------------------------------------------------------------------
# Summary
# ----------------------------------------------------------------------

echo
total=$((pass + fail))
if [[ $fail -eq 0 ]]; then
    if [[ $skipped -gt 0 ]]; then
        printf "\033[32m%d/%d passed\033[0m (%d skipped)\n" "$pass" "$total" "$skipped"
    else
        printf "\033[32m%d/%d passed\033[0m\n" "$pass" "$total"
    fi
    exit 0
else
    printf "\033[31m%d/%d passed, %d failed\033[0m\n" "$pass" "$total" "$fail"
    for f in "${failures[@]}"; do printf "  - %s\n" "$f"; done
    exit 1
fi
