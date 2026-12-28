# Invoked by Waybar with the Home Manager theme directory.
set -eu
cd "$1"
case "$(readlink current)" in
  macchiato) next=latte ;;
  latte) next=macchiato ;;
  *) echo "Unknown desktop theme link" >&2; exit 1 ;;
esac
test -d "$next"
ln -sfnT "$next" current

# Refresh only running consumers. Reload Waybar last, as it owns this process.
hyprctl reload || true
swaync-client -rs || true
if tmux has-session 2>/dev/null; then
  tmux source-file "$PWD/current/tmux.conf" || true
fi
pkill -USR1 -u "$UID" -x kitty || true
systemctl --user kill --kill-whom=main --signal=USR2 waybar.service
