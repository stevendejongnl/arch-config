#! /usr/bin/env bash
# Install Herdr (desktop app and herdr-core) for the user and put the
# herdr-config repo in ~/.config/herdr-app. Herdr installs per user, so when
# dcli runs this as root, the steps run as the user who called sudo.

set -u

if [ "$(id -u)" -eq 0 ]; then
  exec sudo -u "$SUDO_USER" -H bash "$0" "$@"
fi

repo_url="git@github.com:stevendejongnl/herdr-config.git"
config_dir="$HOME/.config/herdr-app"

install_herdr() {
  if [ -x "$HOME/.local/bin/herdr-app" ]; then
    echo "Herdr is installed; it updates itself."
    return
  fi
  echo "Installing Herdr ..."
  curl -fsSL https://releases.herdr.dev/app/install.sh | sh || {
    echo "Error: the Herdr installer failed."
    exit 1
  }
}

# A config folder Herdr already made (not a git repo) takes the repo's files;
# files the repo does not have stay.
install_config() {
  if [ -d "$config_dir/.git" ]; then
    echo "Updating $config_dir ..."
    git -C "$config_dir" pull --ff-only origin main \
      || echo "  (pull failed: keeping the existing checkout)"
    return
  fi
  echo "Cloning $repo_url -> $config_dir ..."
  mkdir -p "$config_dir"
  git -C "$config_dir" init -q -b main
  git -C "$config_dir" remote add origin "$repo_url"
  git -C "$config_dir" fetch -q origin main || {
    echo "Error: could not fetch herdr-config (SSH auth / network)."
    exit 1
  }
  git -C "$config_dir" checkout -q -f -B main origin/main
}

link_secret_run() {
  mkdir -p "$HOME/.local/bin"
  ln -sfn "$config_dir/secrets/secret-run" "$HOME/.local/bin/secret-run"
}

install_herdr
install_config
link_secret_run
