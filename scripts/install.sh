#!/bin/zsh
# usage: install.sh trigger              (Mac with the Logi Bolt receiver)
#        install.sh receiver <secret>    (the other Mac)
set -euo pipefail
cd "$(dirname "$0")/.."
ROLE="${1:-}"
DATA="$HOME/Library/Application Support/MXCrossMac"
case "$ROLE" in
  trigger) NAME=MXRingTrigger ;;
  receiver) NAME=MXRingReceiver ;;
  *) echo "usage: $0 trigger | receiver <path to secret.key>"; exit 2 ;;
esac
umask 077
mkdir -p "$DATA" "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ "$ROLE" == trigger ]]; then
  [[ -s "$DATA/secret.key" ]] || openssl rand -hex 32 > "$DATA/secret.key"
elif [[ -n "${2:-}" ]]; then
  cp "$2" "$DATA/secret.key.new" && mv "$DATA/secret.key.new" "$DATA/secret.key"
elif [[ ! -s "$DATA/secret.key" ]]; then
  echo "Copy secret.key from the trigger Mac and pass its path."; exit 2
fi
chmod 600 "$DATA/secret.key"

./scripts/build.sh
LABEL="local.mxcrossmac.$ROLE"
APP="$HOME/Applications/$NAME.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -rf "$APP"
cp -R "build/$NAME.app" "$APP"
rm -f "$PLIST"
plutil -create xml1 "$PLIST"
plutil -insert Label -string "$LABEL" "$PLIST"
plutil -insert ProgramArguments -array "$PLIST"
plutil -insert ProgramArguments.0 -string "$APP/Contents/MacOS/$NAME" "$PLIST"
plutil -insert RunAtLoad -bool true "$PLIST"
plutil -insert KeepAlive -bool true "$PLIST"
plutil -insert ProcessType -string Interactive "$PLIST"
sleep 1
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed $APP"
if [[ "$ROLE" == trigger ]]; then
  echo "Next: copy this file to the other Mac (e.g. AirDrop), then delete the extra copy there:"
  echo "  $DATA/secret.key"
else
  "$APP/Contents/MacOS/$NAME" --prompt-accessibility >/dev/null
  echo "Next: allow $NAME in System Settings > Privacy & Security, then set the Actions Ring shortcut (see README)."
fi
