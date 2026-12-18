#!/bin/bash
# Double-click in Finder: builds Aura, installs it to /Applications and relaunches it.
# Output is also saved to build.log next to this file.
cd "$(dirname "$0")"
{
  echo "=== $(date) ==="
  ./build.sh || { echo "BUILD FAILED"; exit 1; }
  pkill -x Aura 2>/dev/null; sleep 1
  ditto build/Aura.app /Applications/Aura.app
  open /Applications/Aura.app
  echo "INSTALLED /Applications/Aura.app"
} 2>&1 | tee build.log
