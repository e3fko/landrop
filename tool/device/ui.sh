# Drives LanDrop on connected devices for manual test sessions (Git Bash).
# Usage: . tool/device/ui.sh ; texts $P ; tap $P "Odoslať" ; shot $P name ; win tap 350 388
export MSYS_NO_PATHCONV=1 # keeps /sdcard paths intact
T=HA2FNRFT       # tablet
P=RZGYB0YHRTB    # phone
E=emulator-5554
PKG=io.github.e3fko.landrop
DEVICE_TOOLS="$(cygpath -m "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")"
OUT="${OUT:-$(cygpath -m "$TEMP")/landrop-shots}"; mkdir -p "$OUT"
# Fails while something animates on screen, for example a running transfer.
dump(){ adb -s $1 shell "uiautomator dump /data/local/tmp/ld.xml >/dev/null 2>&1; cat /data/local/tmp/ld.xml"; }
texts(){ dump $1 | grep -oE '(text|content-desc)="[^"]+"' | sed -E 's/^[^=]+=//'; }
# tap <device> <regex matched from the start of text or content-desc>
tap(){
  local b
  b=$(dump $1 | tr '>' '\n' | grep -E "(text|content-desc)=\"($2)" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | tail -1 | grep -oE '[0-9]+' | tr '\n' ' ')
  [ -z "$b" ] && { echo "no '$2' on $1"; return 1; }
  set -- $1 $b
  adb -s $1 shell input tap $((($2+$4)/2)) $((($3+$5)/2))
}
shot(){ adb -s $1 exec-out screencap -p > "$OUT/$2.png"; }
# win shot 0 0 | win tap <x> <y> : window coordinates as in the saved win.png
win(){ powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$DEVICE_TOOLS/win.ps1")" "$1" "$2" "$3" "$(cygpath -w "$OUT/win.png")"; }
