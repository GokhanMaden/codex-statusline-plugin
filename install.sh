#!/usr/bin/env bash
set -eu

repo=${CODEX_STATUSLINE_REPO:-GokhanMaden/codex-statusline-plugin}
ref=${CODEX_STATUSLINE_REF:-main}
stage=$(mktemp -d)
trap 'rm -f -- "$stage/statusline.sh" "$stage/uninstall.sh"; rmdir -- "$stage"' EXIT

source_dir=
if [[ -n ${BASH_SOURCE[0]:-} && -f ${BASH_SOURCE[0]} ]]; then
  source_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
fi
for file in statusline.sh uninstall.sh; do
  if [[ -n $source_dir ]]; then
    cp -- "$source_dir/$file" "$stage/$file"
  else
    curl -fsSL "https://raw.githubusercontent.com/$repo/$ref/$file" -o "$stage/$file"
  fi
  bash -n "$stage/$file"
  chmod 700 "$stage/$file"
done
"$stage/uninstall.sh" --install "$stage"
