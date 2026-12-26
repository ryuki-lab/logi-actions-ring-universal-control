#!/bin/zsh
# Removes the apps and login items. Settings and the shared key are kept unless --purge is given.
set -euo pipefail
for role in trigger receiver; do
  launchctl bootout "gui/$(id -u)/local.mxcrossmac.$role" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/local.mxcrossmac.$role.plist"
done
rm -rf "$HOME/Applications/MXRingTrigger.app" "$HOME/Applications/MXRingReceiver.app"
if [[ "${1:-}" == --purge ]]; then rm -rf "$HOME/Library/Application Support/MXCrossMac"; fi
echo "Uninstalled."
