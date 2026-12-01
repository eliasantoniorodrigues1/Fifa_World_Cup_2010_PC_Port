#!/usr/bin/env bash
# Launches the native Linux build of the 2010 FIFA World Cup port.
# Expects GameData (the extracted ISO) next to this script or one level up.
cd "$(dirname "$(readlink -f "$0")")"
[ -e GameData ] || ln -sfn ../GameData GameData

# Keep one previous console log and start a new one past 5 MB.
if [ -f run.log ] && [ "$(stat -c %s run.log)" -gt 5242880 ]; then
  mv -f run.log run.log.1
fi
echo "[run.sh] start $(date '+%F %T') pid=$$ parent=$PPID ($(ps -o comm= -p "$PPID" 2>/dev/null))" >> run.log

# Optional tuning/diagnostic variables, one "export NAME=value" per line.
[ -f run.env ] && . ./run.env

if [ "$FWC_RENDERDOC" = 1 ]; then
  # Frame capture for debugging: F12 or PrtScrn saves the next frame to
  # /tmp/RenderDoc (needs RenderDoc's Vulkan layer, shipped with SteamOS).
  export ENABLE_VULKAN_RENDERDOC_CAPTURE=1
else
  # Keep the RenderDoc capture layer out of the game: it draws a "Capturing
  # Vulkan" bar over the image and costs performance (it also makes the
  # runtime enable GPU debug markers). The Steam overlay is untouched.
  unset ENABLE_VULKAN_RENDERDOC_CAPTURE
  export VK_LOADER_LAYERS_DISABLE="${VK_LOADER_LAYERS_DISABLE:+$VK_LOADER_LAYERS_DISABLE,}VK_LAYER_RENDERDOC_Capture,*renderdoc*"
  if [ -n "$LD_PRELOAD" ]; then
    LD_PRELOAD="$(printf '%s' "$LD_PRELOAD" | tr ': ' '\n\n' | grep -v -i renderdoc | paste -sd:)"
    export LD_PRELOAD
  fi
fi

# Profiling: FWC_PERF=<output file> runs the game under perf (user space only).
# A pipeline runs in a subshell, so `exec ... | tee` does not end this script:
# each launch below must exit explicitly (otherwise a profiled run fell
# through and started the game a second time when it was closed).
if [ -n "$FWC_PERF" ] && command -v perf >/dev/null; then
  # Ten-second chunks: Steam kills perf with the game, which would leave a
  # single output file empty; finished chunks survive that.
  perf record -q -e cpu-clock:u -F 499 --switch-output=10s -o "$FWC_PERF" -- "./FIFA World Cup 2010" "$@" 2>&1 | tee -a run.log
  exit "${PIPESTATUS[0]}"
fi

"./FIFA World Cup 2010" "$@" 2>&1 | tee -a run.log
exit "${PIPESTATUS[0]}"
