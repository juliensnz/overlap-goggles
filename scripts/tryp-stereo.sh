#!/bin/bash
# Starts TRYP FPV (Unreal Engine 5.7, Steam) rendering both eyes side by side for `goggle-osd stereo --window TRYP`.
# TRYP deletes its user Game.ini at each launch (after reading it), so this writes it every time.
#   ./scripts/tryp-stereo.sh [eye offset in TRYP units (scale unknown: 3.2 and 1 look metres apart, try 0.03), default 3.2] [FOV in degrees, default 90]
# Then: swift run -c release goggle-osd stereo --window TRYP --fps 60 --mbps 20 --converge -227
# (-227: Unreal's emulated headset slides each eye's view by a fixed amount, see README.md "Sims in stereo").
set -euo pipefail
eye="${1:-3.2}"
fov="${2:-90}"
config="$HOME/Library/Application Support/Epic/TrypFPV/Saved/Config/Mac"
game="$HOME/Library/Application Support/Steam/steamapps/common/TRYP FPV/TrypFPV.app/Contents/MacOS/TrypFPV-Mac-Shipping"
[ -x "$game" ] || { echo "TRYP FPV not found at $game" >&2; exit 1; }
pgrep -f TrypFPV-Mac-Shipping >/dev/null && { echo "TRYP is already running: quit it first (Cmd+Q)" >&2; exit 1; }
mkdir -p "$config"
cat > "$config/Game.ini" <<EOF
; Written by overlap-goggles' tryp-stereo.sh: Unreal's fake stereo device as a parallel stereo camera.
[/Script/EngineSettings.GeneralProjectSettings]
EyeOffsetForFakeStereoRenderingDevice=$eye
FOVForFakeStereoRenderingDevice=$fov
EOF
# Auto exposure, temporal AA and lens flares are computed for one view and break the second one (washed out, pink).
# Don't switch Lumen to screen-space GI (r.DynamicGlobalIlluminationMethod 2): its history breaks the second view too.
"$game" -emulatestereo -windowed -ResX=2048 -ResY=576 \
  -ExecCmds="r.EyeAdaptationQuality 0, r.AntiAliasingMethod 1, r.LensFlareQuality 0" >/dev/null 2>&1 &
echo "TRYP started (pid $!), eye offset ${eye}, FOV ${fov} degrees"
