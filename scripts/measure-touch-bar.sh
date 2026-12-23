#!/bin/zsh
# Measures what Pix costs the Touch Bar, scene by scene: for each scene it runs the installed app, a
# candidate build and no Pix, records TouchBarServer and Pix CPU (powermetrics) plus ~60 bar frames, and
# prints a Markdown summary (median CPU ms/s, frame pairs changed). Run it by hand in your own terminal
# (powermetrics needs sudo); never in CI.
#   scripts/measure-touch-bar.sh [--build PATH] [--seconds N] [--scenes "desk agent window"] [--out DIR]
# defaults: build/Pix.app, 50 seconds per scene, all three scenes, a fresh temp dir.
# Scenes: desk (desk at rest), agent (desk while an Agent works), window (window Stroll, Finder in front).
# The Touch Bar goes dark after ~60 s without input and then costs nothing, so while it runs keep the bar
# lit by nudging the mouse every ~20 s. No clicks: a click changes the front app.
# Median of column 3 (CPU ms/s) over the powermetrics rows named $2 in file $1.
median_cpu() {
    awk -v name=$2 '$1 == name { print $3 }' $1 | sort -n |
        awk '{ v[NR] = $1 } END { if (NR) printf "%.1f", NR % 2 ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2; else printf "n/a" }'
}

front_bundle() { lsappinfo info -only bundleid "$(lsappinfo front)" | sed -n 's/.*bundleID="\(.*\)"/\1/p'; }
[[ $ZSH_EVAL_CONTEXT == *:file* ]] && return  # sourced (to test median_cpu): stop here

cd "$(dirname "$0")/.." || exit 1
INSTALLED=/Applications/Pix.app BUILD=build/Pix.app SECONDS_PER=50 SCENES="desk agent window" OUT=
while (( $# )); do
    case $1 in
        --build) BUILD=$2 ;; --seconds) SECONDS_PER=$2 ;; --scenes) SCENES=$2 ;; --out) OUT=$2 ;;
        *) echo "unknown option $1" >&2; exit 1 ;;
    esac
    (( $# > 1 )) || { echo "$1 needs a value" >&2; exit 1; }
    shift 2
done
for scene in ${=SCENES}; do [[ $scene == (desk|agent|window) ]] || { echo "unknown scene $scene" >&2; exit 1; }; done
BUILD=${BUILD:A}
OUT=${OUT:-$(mktemp -d)/measure-touch-bar}; mkdir -p $OUT
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
SESSION=pix://agent/%s?session=measure-touch-bar

ORIG_FRONT=$(front_bundle)
FRAMEDIFF=.build/framediff
if [[ ! -x $FRAMEDIFF || scripts/framediff.swift -nt $FRAMEDIFF ]]; then
    mkdir -p .build && swiftc -O scripts/framediff.swift -o $FRAMEDIFF || exit 1
fi
sudo -v || { echo "sudo is needed for powermetrics" >&2; exit 1; }

restore() {
    pkill -x Pix; sleep 2
    [[ -d $BUILD ]] && $LSR -u $BUILD
    $LSR -f $INSTALLED; open -g -a $INSTALLED
    [[ -n $ORIG_FRONT ]] && open -b $ORIG_FRONT
}
trap 'exit 130' INT TERM  # exiting runs the EXIT trap, which restores
trap restore EXIT

# switch_to <app or empty>: quit Pix, then launch that app and let its Greeting finish.
switch_to() {
    pkill -x Pix; sleep 3
    [[ -n $1 ]] && open -g -a $1
    sleep 20
}

# run_scene <scene> <variant label> <has pix>
run_scene() {
    local scene=$1 variant=$2 pix=$3 base=$OUT/$1-$2
    case $scene in
        desk)   [[ -n $pix ]] && open -g "$(printf $SESSION done)" ;;
        agent)  [[ -n $pix ]] && open -g "$(printf $SESSION working)" ;;
        window) open -a Finder ;;
    esac
    sleep 5
    sudo -v
    echo ">> $scene / $variant: ~$SECONDS_PER s. Keep nudging the mouse every ~20 s, no clicks." >&2
    mkdir -p $base-frames
    for i in {01..60}; do screencapture -x -b $base-frames/f$i.png; done
    sudo powermetrics --samplers tasks --show-process-energy -i 5000 -n $((SECONDS_PER / 5)) > $base.txt 2>/dev/null
    [[ $scene == agent && -n $pix ]] && open -g "$(printf $SESSION done)"
    [[ $scene == window && -n $ORIG_FRONT ]] && open -b $ORIG_FRONT
    echo "| $scene | $variant | $(median_cpu $base.txt TouchBarServer) | $(median_cpu $base.txt Pix) | $($FRAMEDIFF $base-frames/*.png | sed 's/^changed //') |" >> $OUT/summary.md
}

echo "| Scene | Variant | TouchBarServer ms/s | Pix ms/s | Frame pairs changed |" > $OUT/summary.md
echo "|---|---|---|---|---|" >> $OUT/summary.md
for scene in ${=SCENES}; do
    switch_to $INSTALLED; run_scene $scene installed yes
    if [[ -d $BUILD ]]; then switch_to $BUILD; run_scene $scene candidate yes
    else echo "note: $BUILD not found, skipping the candidate variant" >&2; fi
    switch_to ""; run_scene $scene no-pix ""
done
cat $OUT/summary.md
echo "raw files: $OUT" >&2
