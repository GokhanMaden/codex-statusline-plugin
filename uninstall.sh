#!/usr/bin/env bash
# The installer and uninstaller share this config transaction.
set -eu
umask 077

die() { printf 'statusline: %s\n' "$*" >&2; exit 1; }

mode=uninstall
stage=
if [[ ${1:-} == --install && $# == 2 ]]; then
  mode=install
  stage=$2
elif [[ $# != 0 ]]; then
  die "Usage: $0"
fi

for dependency in codex jq; do
  command -v "$dependency" >/dev/null 2>&1 || die "$dependency is required"
done
codex_home=${CODEX_HOME:-$HOME/.codex}
[[ $mode != install ]] || mkdir -p -- "$codex_home"
if [[ ! -d $codex_home ]]; then
  printf 'Codex Statusline is already uninstalled.\n'
  exit 0
fi
CODEX_HOME=$(cd "$codex_home" && pwd -P)
export CODEX_HOME
dest=$CODEX_HOME/statusline
config=$CODEX_HOME/config.toml
backup=$CODEX_HOME/config.toml.statusline-backup
receipt=$dest/previous.json

[[ ! -L $dest && ! -L $config && ! -L $backup && ! -L $receipt ]] ||
  die 'Refusing to edit a symbolic link'
if [[ $mode == uninstall && ! -f $receipt ]]; then
  printf 'Codex Statusline is already uninstalled.\n'
  exit 0
fi

lock=$CODEX_HOME/.statusline-install.lock
mkdir -- "$lock" 2>/dev/null || die 'Another statusline installation or removal is in progress'
cleanup() {
  exec 3>&- 4<&-
  rm -f -- "$lock/input" "$lock/previous.json"
  rmdir -- "$lock"
}
trap cleanup EXIT
mkfifo "$lock/input"
exec 4< <(cd "$lock" && codex app-server <"$lock/input")
exec 3>"$lock/input"
printf '%s\n' '{"id":0,"method":"initialize","params":{"clientInfo":{"name":"codex-statusline","version":"0.1.0"}}}' >&3

read_reply() {
  local id=$1 line
  while IFS= read -r -t 15 line <&4; do
    if jq -e --argjson id "$id" '.id == $id' >/dev/null <<< "$line"; then
      if jq -e 'has("error")' >/dev/null <<< "$line"; then
        die "$(jq -r '.error.message' <<< "$line")"
      fi
      printf '%s\n' "$line"
      return
    fi
  done
  die 'Codex app-server did not answer the configuration request'
}

read_reply 0 >/dev/null
printf '%s\n' '{"method":"initialized"}' '{"id":1,"method":"config/read","params":{"includeLayers":true}}' >&3
snapshot=$(read_reply 1)
user_layer=$(jq -ce --arg file "$config" '.result.layers[] | select(.name.type == "user" and .name.file == $file)' <<< "$snapshot") ||
  die 'Could not identify the user configuration layer'
version=$(jq -er '.version' <<< "$user_layer")
keys='["features.tui_extensions_statusline","tui.status_line_provider","mcp_servers.codex-statusline"]'
previous=$(jq -c --argjson keys "$keys" '.config as $config | [$keys[] | . as $key | $config | getpath($key | split("."))]' <<< "$user_layer")
desired=$(jq -nc --arg script "$dest/statusline.sh" '
  [true, {server:"codex-statusline",tool:"statusline"}, {command:$script,startup_timeout_sec:10}]')

confirm() {
  local answer=
  [[ ${CODEX_STATUSLINE_FORCE:-0} != 1 ]] || return 0
  if (: </dev/tty) 2>/dev/null; then
    printf '%s [y/N] ' "$1" >/dev/tty
    IFS= read -r answer </dev/tty || answer=
  fi
  case $answer in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

if [[ $mode == install ]]; then
  if jq -e --argjson current "$previous" --argjson desired "$desired" '
    def conflict($actual; $expected): $actual != null and $actual != $expected;
    conflict($current[1]; $desired[1]) or conflict($current[2]; $desired[2])
    or ($current[1] == null and (.result.config.tui.status_line_provider // "default") != "default")
    or ($current[1] == null and .result.config.tui.status_line != null)
  ' >/dev/null <<< "$snapshot" &&
    ! confirm 'An existing statusline or MCP registration will be replaced. Continue?'; then
    printf 'Installation cancelled. Set CODEX_STATUSLINE_FORCE=1 to confirm without a terminal.\n'
    exit 0
  fi

  mkdir -p -- "$dest"
  if [[ ! -e $backup ]]; then
    (set -o noclobber
      if [[ -f $config ]]; then cat -- "$config"; fi > "$backup"
    )
  fi
  if [[ ! -e $receipt ]]; then
    jq -nc --argjson previous "$previous" --argjson installed "$desired" \
      '{previous:$previous,installed:$installed}' > "$lock/previous.json"
    mv -- "$lock/previous.json" "$receipt"
  fi
  for file in statusline.sh uninstall.sh; do
    [[ ! -L $dest/$file ]] || die 'Refusing to replace a symbolic link'
    temp_file=$(mktemp "$dest/.statusline.XXXXXX")
    cp -- "$stage/$file" "$temp_file"
    chmod 700 "$temp_file"
    mv -f -- "$temp_file" "$dest/$file"
  done
  values=$desired
else
  values=$(jq -ce --argjson current "$previous" '
    if (.previous | type) != "array" or (.installed | type) != "array" then
      error("Invalid installation record")
    else
      . as $receipt | [range(3) as $i |
        if $current[$i] == $receipt.installed[$i] then $receipt.previous[$i] else $current[$i] end]
    end
  ' "$receipt")
  if jq -e --argjson values "$values" --argjson desired "$desired" '
    $values[1] == $desired[1] or ($values[2].command? == $desired[2].command)
  ' >/dev/null <<< null; then
    die 'Your edited configuration still references the installed script. Remove that reference first.'
  fi
fi

request=$(jq -nc --arg version "$version" --argjson keys "$keys" \
  --argjson previous "$previous" --argjson values "$values" '
  {id:2,method:"config/batchWrite",params:{expectedVersion:$version,
    edits:[range($keys | length) as $i | select($previous[$i] != $values[$i])
      | {keyPath:$keys[$i],value:$values[$i],mergeStrategy:"replace"}]}}')
if jq -e '.params.edits | length > 0' >/dev/null <<< "$request"; then
  printf '%s\n' "$request" >&3
  read_reply 2 >/dev/null
fi

if [[ $mode == install ]]; then
  printf 'Installed Codex Statusline. Restart Codex to load it.\nUninstall with %s/uninstall.sh\n' "$dest"
else
  rm -f -- "$dest/statusline.sh" "$dest/uninstall.sh" "$receipt"
  rmdir -- "$dest" 2>/dev/null || true
  printf 'Uninstalled Codex Statusline. Restart Codex to reload your settings.\n'
fi
