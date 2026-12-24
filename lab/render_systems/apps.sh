#!/bin/bash
# apps.sh BIN BOOKS.app [PART...]: drives our programs with real input on this macOS, then runs those that check
# themselves. Start it in the repository. BIN holds the release builds, each named after its package, such as
# `platform_bar`, `studio` and `panes`. It presses keys and moves the pointer, and changes the look of the system, so use
# a Mac that nobody works on. Pictures and logs are in /tmp/out: somebody has to look at the pictures.
B=$1; APP=$2; shift 2; here=$(dirname "$0"); out=/tmp/out; rm -rf $out; mkdir -p $out
D=$B/platform_drive; CMD=1048576
shot() { screencapture -x /tmp/shot.png; sips -Z 1280 -s format jpeg /tmp/shot.png --out $out/$1.jpg >/dev/null; }
find() { osascript -l JavaScript $here/find.js "$@" 2>&1; }
click() { local at; at=$(find "$@"); case $at in [0-9]*) $D move $at wait 250 click wait 500;; *) echo "   CANNOT FIND $2: $at";; esac; }
begin() { name=$1; shift; "$B/$name" "$@" >$out/$name.log 2>&1 & pid=$!; sleep 3; kill -0 $pid 2>/dev/null || { echo "   ENDED AT ONCE"; cat $out/$name.log; }; }
menu() { osascript -e "tell application \"System Events\" to tell process \"$1\" to click menu item \"$3\" of menu 1 of menu bar item \"$2\" of menu bar 1" >/dev/null 2>&1 || echo "   NO MENU $2 > $3"; }
quit() { $D mods $CMD key 12 mods 0 wait 1200; if kill -0 $pid 2>/dev/null; then echo "   still runs after Command-Q"; kill -9 $pid; else wait $pid 2>/dev/null; echo "   Command-Q ended it with $?"; fi; [ ! -s $out/$name.log ] || sed 's/^/   says: /' $out/$name.log | cut -c1-200 | tail -12; sleep 1; }
dark() { osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1"; sleep 1.5; }

frame() { osascript -e "tell application \"System Events\" to tell process \"$1\" to get {position, size} of window 1" | tr -d ,; }

books() { pkill -9 -x Books; sleep 1; open -n "$APP"; sleep 3; pid=$(pgrep -x Books); name=Books; : >$out/Books.log
  for i in 1 2 3 4 5 6 7 8; do $D key 14 key 46 key 0 key 36; done; $D mods 524288 key 14 mods 0 key 14 key 36 wait 300; shot books-1
  click Books More; shot books-2; click Books "Who wrote it?"; sleep 1.5; shot books-3
  $D move $(find Books ema) wait 200 pan 0 -4 1 pan 0 -200 2 pan 0 -200 2 pan 0 0 4 wait 1200; shot books-4
  find Books ALL | sort | uniq -c | sort -rn | head -5 | sed 's/^/   /'; quit; }
menus() { begin platform_menus; click platform_menus More; shot menus-1; click platform_menus "Move to"; shot menus-2; click platform_menus Desktop; shot menus-3
  find platform_menus ALL | grep -m1 "did" | sed 's/^/   /'; quit; }
list() { begin platform_list; $D move 640 300 wait 200 pan 0 -4 1 pan 0 -300 2 pan 0 -300 2 pan 0 -300 2 pan 0 0 4 wait 900 wheel 0 -10 wait 900; $D move 448 236 wait 250 click wait 500; shot list-1
  set -- $(frame platform_list); echo "   window $*"; $D move $(($1 + $3 - 2)) $(($2 + $4 - 2)) wait 400 down wait 200 drag $(($1 + $3 + 200)) $(($2 + $4 + 120)) 40 800 wait 200 up wait 600; shot list-2; echo "   window $(frame platform_list)"; quit; }
bar() { mkdir -p /tmp/bar; rm -f /tmp/bar/*; echo one >/tmp/bar/one.txt; begin platform_bar
  osascript -e 'tell application "System Events" to tell process "platform_bar" to get name of every menu bar item of menu bar 1' | sed 's/^/   bar: /'
  menu platform_bar Do Count; $D mods $CMD key 2 mods 0 wait 300 key 4 key 34 wait 300
  at=$(osascript -e 'tell application "System Events" to tell process "platform_bar" to get position of menu bar item "Do" of menu bar 1' | tr -d ','); $D move $((${at%% *} + 12)) 10 wait 300 down wait 100 up wait 900; shot bar-1; $D key 53 wait 500
  $D mods 1179648 key 1 mods 0 wait 2500; shot bar-2; $D key 36 wait 1500
  $D mods $CMD key 31 mods 0 wait 2500; shot bar-3; $D key 53 wait 1200
  $D mods $CMD key 0 mods 0 wait 100 key 51 wait 300; quit; }
look() { dark false; begin platform_look; shot look-1; dark true; shot look-2; dark false; quit; dark true; }
leave() { begin platform_leave; $D mods $CMD key 13 mods 0 wait 900; shot leave-1; click platform_leave "Don't Save"; shot leave-2
  $D mods $CMD key 12 mods 0 wait 900; shot leave-3; click platform_leave Save; shot leave-4; quit; }
studio() { rm -rf /tmp/work; cp -r pkg/scene /tmp/work; begin studio /tmp/work; click studio color.blood; $D move 700 120 wait 200 click wait 200 key 7 key 7 wait 400; shot studio-1
  $D mods 1179648 key 35 mods 0 wait 700; shot studio-2; $D key 53 wait 300 mods $CMD key 1 mods 0 wait 900; diff pkg/scene/color.blood /tmp/work/color.blood | sed 's/^/   saved: /'
  $D key 7 wait 200 mods $CMD key 12 mods 0 wait 900; shot studio-3; $D key 53 wait 500
  $D mods 1310720 key 3 mods 0 wait 2500; shot studio-4; echo "   full screen: $(frame studio)"; $D mods 1310720 key 3 mods 0 wait 2500; echo "   and back: $(frame studio)"
  $D mods $CMD key 1 mods 0 wait 900; quit; }
guide() { for p in files inspect panes tree window; do echo "-- $p"; begin $p
  [ $p != panes ] || { set -- $(frame panes); $D move $(($1 + 158)) $(($2 + 200)) wait 500 down wait 100 drag $(($1 + 258)) $(($2 + 200)) 20 400 up wait 400; }
  shot guide-$p; quit; done; }
run() { local name=$1; shift; perl -e 'alarm 240; exec @ARGV' "$@" >$out/run-$name.log 2>&1; echo "== $name exit $?, $(wc -l <$out/run-$name.log | tr -d ' ') lines"; }
checks() {
  run access $B/access_mac; tail -1 $out/run-access.log
  run ranges $B/platform_ranges; tail -1 $out/run-ranges.log
  run metal $B/render_metal; grep -c "largest difference" $out/run-metal.log; grep "largest difference" $out/run-metal.log | grep -v ", 0 by more than 1" ; grep -o "largest difference [0-9]*" $out/run-metal.log | sort | uniq -c
  run glyphs $B/render_glyphs check; tail -3 $out/run-glyphs.log
  run failures $B/render_failures; tail -2 $out/run-failures.log | cut -c1-200
  MTL_DEBUG_LAYER=1 MTL_DEBUG_LAYER_ERROR_MODE=assert run validated $B/render_metal; grep -iE "error|assert|validation" $out/run-validated.log | head -3
}
[ $# -gt 0 ] || set -- books menus list bar look leave studio guide checks
for part in "$@"; do echo "== $part"; $part; done
