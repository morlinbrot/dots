#!/bin/sh
# Link the shared clone in /opt/dots for one or more users, and make zsh their login shell.
#
#   setup/link-users.sh alice bob

set -eu

[ $# -gt 0 ] || { echo "Usage: $0 USER..." >&2; exit 1; }

for u in "$@"; do
  echo "==> $u"
  sudo -u "$u" -H sh -c 'cd && ln -sfn /opt/dots ~/dots && ~/dots/install'
  sudo chsh -s "$(grep -m1 '/zsh$' /etc/shells)" "$u"
done
