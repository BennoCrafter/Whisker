#!/bin/zsh
# Permanently removes Logi Options+, its helpers, data and permissions.
# Keeps LogiRightSight, the webcam helper. Run as your normal user: it asks for the admin password.
# `sh script` would ignore the first line and run this in bash.
[ -n "${ZSH_VERSION:-}" ] || exec /bin/zsh "$0" "$@"
set -u
[[ $EUID -eq 0 ]] && { echo "Run this without sudo."; exit 1; }

support="/Library/Application Support"
system_paths=(
  "/Applications/logioptionsplus.app"
  "/Applications/Utilities/Logi Options+ Driver Installer.bundle"
  "/Applications/Utilities/LogiPluginService.app"
  "$support/Logi"
  "$support/Logitech.localized/LogiOptionsPlus"
  "/Library/LaunchAgents/com.logi.optionsplus.plist"
  "/Library/LaunchDaemons/com.logi.optionsplus.updater.plist"
  "/Library/Logs/Logi"
  "/tmp/logi.optionsplus.updater.log"
)
user_paths=(
  "$HOME/Library/Application Support/Logi"
  "$HOME/Library/Application Support/LogiOptionsPlus"
  "$HOME/Library/Logs/xlog_logitech"
)
domains=(com.logi.cp-dev-mgr com.logi.lps.settings com.logi.optionsplus com.logi.optionsplus.driverhost com.logi.pluginservice)

echo "This permanently deletes, including all Options+ settings and profiles:"
printf '  %s\n' "${system_paths[@]}" "${user_paths[@]}" "${domains[@]/%/ (preferences and permissions)}"
echo "It keeps: $support/Logitech.localized/LogiRightSightForWebcams"
read -r "answer?Type 'delete' to continue: "
[[ $answer == delete ]] || { echo "Nothing was changed."; exit 1; }
sudo -v || exit 1

echo "Stopping services"
launchctl bootout "gui/$UID/com.logi.cp-dev-mgr" 2>/dev/null
sudo launchctl bootout system/com.logi.optionsplus.updater 2>/dev/null
for name in logioptionsplus logioptionsplus_agent logioptionsplus_updater LogiPluginService LogiPluginServiceNative LogiPluginServiceExt; do
  sudo pkill -x "$name"
done

# Before deleting the apps, because tccutil has to find them by bundle ID.
echo "Resetting privacy permissions"
for domain in $domains; do tccutil reset All "$domain" >/dev/null 2>&1; done

echo "Deleting files"
sudo rm -rf -- "${system_paths[@]}"
rm -rf -- "${user_paths[@]}"
for domain in $domains; do
  defaults delete "$domain" 2>/dev/null
  rm -f -- "$HOME/Library/Preferences/$domain.plist"
done
for receipt in com.logi.installer.pluginservice.media.package com.logi.installer.pluginservice.package; do
  sudo pkgutil --forget "$receipt" 2>/dev/null
done
# Only the Homebrew record is left. Its own uninstaller would fail without the app.
command -v brew >/dev/null && rm -rf -- "$(brew --prefix)/Caskroom/logi-options+"

left=()
for path_ in "${system_paths[@]}" "${user_paths[@]}"; do [[ -e $path_ ]] && left+=("$path_"); done
if (( ${#left} )); then
  echo "Could not delete:"; printf '  %s\n' "${left[@]}"; exit 1
fi
echo "Done. Turn the mouse off and on once, then start Daumenkino."
