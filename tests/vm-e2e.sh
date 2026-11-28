#!/bin/bash
# amun-lutris/tests/vm-e2e.sh — runs INSIDE the kora VM (amun/test --post)
# after amun core and amun lutris have converged.
#   x86_64: asserts the stack, then launches Lutris headless under Xvfb and
#           captures /tmp/lutris-l2.png - the L2 visual artifact
#   other:  asserts the role refused and installed nothing
set -euo pipefail
log()  { echo "[e2e] $*"; }
fail() { echo "[e2e] FAIL: $*" >&2; exit 1; }
LUTRIS=/usr/games/lutris
installed() { dpkg-query -W -f='${db:Status-Status}\n' "$1" 2>/dev/null | grep -qx installed; }   # \n: amd64+i386 print two records

if [ "$(uname -m)" != "x86_64" ]; then
  log "non-x86_64 guest ($(uname -m)): amun-lutris must have refused"
  ! installed lutris || fail "lutris installed on a non-x86 host"
  ! dpkg --print-foreign-architectures | grep -qx i386 || fail "i386 enabled on a non-x86 host"
  log "PASS (clean refusal)"
  exit 0
fi

log "host checks (amun lutris outcome)"
dpkg --print-foreign-architectures | grep -qx i386 || fail "i386 not enabled"
for p in lutris gamemode mangohud vulkan-tools mesa-vulkan-drivers; do
  installed "$p" || fail "$p not installed"
done
if apt-cache policy gamescope 2>/dev/null | grep -q 'Candidate: [^(]'; then
  installed gamescope || fail "gamescope not installed although the release packages it"
else
  log "gamescope is not packaged on this release (24.04) - skipped"
fi
for p in libvulkan1:i386 mesa-vulkan-drivers:i386 libgl1:i386 libgamemode0:i386; do
  installed "$p" || fail "$p not installed"
done
! installed snapd || fail "snapd present"
! installed wine  || fail "system wine present (lutris_system_wine is false)"
if command -v nvidia-smi >/dev/null 2>&1; then
  while read -r pkg ver; do
    [ -n "$pkg" ] || continue
    series="${pkg#libnvidia-gl-}"; series="${series%:amd64}"
    i386ver=$(dpkg-query -W -f='${Version}' "libnvidia-gl-${series}:i386" 2>/dev/null || true)
    [ "$i386ver" = "$ver" ] || fail "libnvidia-gl-${series}:i386 is '$i386ver', amd64 is '$ver'"
    echo "[e2e] EVIDENCE nvidia pair: libnvidia-gl-${series} amd64=i386=$ver"
  done < <(dpkg-query -W -f='${binary:Package} ${Version} ${db:Status-Status}\n' 'libnvidia-gl-*' 2>/dev/null | awk '$1 ~ /:amd64$/ && $3=="installed"{print $1, $2}')
else
  log "no nvidia-smi: Mesa path (no NVIDIA pair to check)"
fi
test -d "$HOME/Games" || fail "Games dir missing"
CFG="$HOME/.config/lutris/system.yml"
grep -q "^  game_path: $HOME/Games\$" "$CFG" || fail "system.yml game_path"
grep -q "^  gamemode: true\$" "$CFG"        || fail "system.yml gamemode"
grep -q "Managed by amun (lutris role)" "$CFG" || fail "system.yml header"
LUTRIS_VER=$(/usr/bin/python3 -c 'import lutris; print(lutris.__version__)') || fail "lutris python package does not import"
log "host checks OK: lutris $LUTRIS_VER"

log "installing test-only tools (xvfb+xauth, imagemagick, x11-utils, dbus)"
sudo apt-get install -y -qq --no-install-recommends xvfb xauth imagemagick x11-utils dbus >/dev/null

vulkaninfo --summary 2>/dev/null | grep -q deviceName || fail "no Vulkan device (mesa-vulkan-drivers should give llvmpipe at least)"
echo "[e2e] EVIDENCE vulkan device: $(vulkaninfo --summary 2>/dev/null | grep -m1 deviceName | sed 's/.*= //')"

log "launching Lutris under Xvfb for the L2 screenshot (runtime download skipped)"
export LUTRIS_SKIP_INIT=1
dbus-run-session -- xvfb-run -a -s "-screen 0 1600x1000x24" bash -c '
  '"$LUTRIS"' -d >/tmp/lutris-l2.log 2>&1 &
  pid=$!
  seen=0
  for i in $(seq 1 60); do
    if xwininfo -root -tree 2>/dev/null | grep -qi lutris; then seen=1; break; fi
    sleep 1
  done
  sleep 8
  import -window root /tmp/lutris-l2.png
  kill $pid 2>/dev/null || true
  wait $pid 2>/dev/null || true
  exit $(( 1 - seen ))
' || fail "no Lutris window appeared under Xvfb (see /tmp/lutris-l2.log)"

identify -format '%w %h' /tmp/lutris-l2.png | grep -qx '1600 1000' || fail "screenshot has unexpected geometry"
SD=$(convert /tmp/lutris-l2.png -colorspace Gray -format '%[fx:standard_deviation]' info:)
awk -v sd="$SD" 'BEGIN{exit !(sd > 0.02)}' || fail "screenshot is blank (stddev $SD)"
! grep -E '(i386|x86_64) \S+ missing \(needed by' /tmp/lutris-l2.log || fail "Lutris reports missing 32/64-bit libraries"
echo "[e2e] EVIDENCE lutris window: yes; screenshot /tmp/lutris-l2.png 1600x1000 stddev=$SD"
# The harness tears the VM down after this script unless DEBUG=1, so the
# artifact also travels in the log: sed -n 's/^.*PNG-BASE64 //p' log | base64 -d > lutris-l2.png
echo "[e2e] PNG-BASE64 $(base64 -w0 /tmp/lutris-l2.png)"
echo "[e2e] EVIDENCE lutris log tail:"; tail -n 5 /tmp/lutris-l2.log | sed 's/^/[e2e]   /'
log "PASS - copy the artifact with: KORA_HOME=<home> kora copy vm:/tmp/lutris-l2.png ./lutris-l2.png"
