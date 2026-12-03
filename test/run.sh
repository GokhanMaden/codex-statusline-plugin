#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
work=$(mktemp -d)
# Keep this isolated directory available for debugging if an assertion fails.
report_failure() {
  if [[ $1 != 0 ]]; then
    printf 'Test files: %s\n' "$work" >&2
  fi
}
trap 'report_failure "$?"' EXIT
export CODEX_HOME="$work/codex home" CODEX_STATUSLINE_NOW=1796276000
export CODEX_STATUSLINE_GIT_TTL=0 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
unset CODEX_STATUSLINE_FORCE
provider=${CODEX_STATUSLINE_TEST_PROVIDER:-$root/statusline.sh}

check() {
  local name=$1 actual=$2
  diff -u "$root/test/expected/$name.txt" <(printf '%s\n' "$actual")
}

request() {
  jq -c '{jsonrpc:"2.0",id:1,method:"resources/read",params:{
    uri:"ui://codex-statusline/footer",_meta:{"com.openai/codex-statusline-state":.}}}'
}

render() {
  request | "$provider" | jq -e '.result.contents[0].text | fromjson'
}

for fixture in "$root"/test/fixtures/*.json; do
  name=$(basename "$fixture" .json)
  tree=$(HOME=/fixture/home render < "$fixture")
  jq -e '.type == "row" and .props.wrap == "wrap"
    and all(.children[] | select(.type == "row"); .props.wrap == "wrap")' >/dev/null <<< "$tree"
  check "$name" "$(jq -r '
    def plain_text:
      if type == "string" then .
      else (if .type == "row" then " " * .props.gap else "" end) as $gap
        | [.children[] | plain_text] | join($gap)
      end;
    plain_text' <<< "$tree")"
  check "$name.colors" "$(jq -r '
    recurse(.children[]? | objects) | select(.props.color != null)
    | (.props.color + (if .props.weight == "bold" then " bold " else " " end)) + (.children[0] | gsub("^ +| +$"; ""))' <<< "$tree")"
done

for cwd in /fixture/home /fixture/home-other; do
  expected=$cwd
  [[ $cwd != /fixture/home ]] || expected='~'
  jq -nc --arg cwd "$cwd" '{thread:{workspace:{cwd:$cwd}}}' |
    HOME=/fixture/home render |
    jq -e --arg expected "$expected" '.children[-1].children == [
      {type:"text",props:{color:"blue"},children:[$expected]}
    ]' >/dev/null
done

for threshold in '49 green' '50 yellow' '79 yellow' '80 red'; do
  IFS=' ' read -r percent color <<< "$threshold"
  jq -nc --argjson percent "$percent" '{
    thread:{usage:{context:{used_percentage:$percent}}},
    account:{rate_limits:[{limit_id:"codex",primary_limit:{window_minutes:300,used_percent:$percent}}]}
  }' | render | jq -e --arg color "$color" '
    .children[0].children[-1].children[1].props.color == $color
    and .children[-1].children[0].props.color == $color' >/dev/null
done

printf '%s\n' '{"id":0,"method":"initialize"}' '{"method":"notifications/initialized"}' \
  '{"id":"tools","method":"tools/list"}' '{"id":3,"method":"resources/read","params":"invalid"}' \
  '{"id":4,"method":"missing"}' 'bad json' | "$provider" | jq -es '
    length == 5 and .[0].result.protocolVersion == "2025-06-18"
    and .[1].id == "tools"
    and .[1].result.tools[0]._meta["openai/ui"].entrypoints[0].resourceUri == "ui://codex-statusline/footer"
    and .[2].error.code == -32602 and .[3].error.code == -32601 and .[4].error.code == -32700
  ' >/dev/null

repo="$work/source repo"
g() { git -C "$repo" -c user.name=Tester -c user.email=test@example.invalid "$@"; }
git_leaf() {
  local color=${1:-cyan}
  jq -nc --arg cwd "$repo" '{thread:{workspace:{cwd:$cwd}}}' | render |
    jq -er --arg color "$color" '.children[-1].children[-1] | select(.props.color == $color) | .children[0]'
}

mkdir "$repo"
g init -qb main
printf 'first\n' > "$repo/tracked"
g add tracked
g commit -qm initial
check git-clean "$(git_leaf)"
printf 'second\n' >> "$repo/tracked"
check git-dirty "$(git_leaf yellow)"
g clone -q . "$work/clone"
repo="$work/clone"
g commit -q --allow-empty -m ahead
check git-ahead "$(git_leaf)"
g switch -qc 'quoted"branch'
[[ $(git_leaf) == '⎇ quoted"branch' ]]

mkdir -p "$CODEX_HOME"
config="$CODEX_HOME/config.toml"
cat > "$config" <<'TOML'
# Keep this comment.
[tui]
status_line = [
  "model",
  "current-dir",
]
status_line_provider = "default"

[features]
tui_extensions_statusline = false
TOML
cp "$config" "$work/original.toml"
if ! (: </dev/tty) 2>/dev/null; then
  (cd "$work" && "$root/install.sh")
  cmp "$config" "$work/original.toml"
  [[ ! -e $CODEX_HOME/statusline ]]
fi
(cd "$work" && CODEX_STATUSLINE_FORCE=1 "$root/install.sh")
cmp "$work/original.toml" "$config.statusline-backup"
codex mcp get codex-statusline --json | jq -e --arg command "$(cd "$CODEX_HOME" && pwd -P)/statusline/statusline.sh" '
  .transport.command == $command' >/dev/null
"$root/install.sh"
cmp "$work/original.toml" "$config.statusline-backup"
printf '\n[projects."/example"]\ntrust_level = "trusted"\n' >> "$config"
"$CODEX_HOME/statusline/uninstall.sh"
grep -q '^status_line_provider = "default"$' "$config"
grep -q '^tui_extensions_statusline = false$' "$config"
grep -q '^# Keep this comment.$' "$config"
grep -q '^trust_level = "trusted"$' "$config"
if grep -q '^\[mcp_servers\.codex-statusline\]' "$config"; then
  printf 'MCP registration was left behind\n' >&2
  exit 1
fi
[[ ! -e $CODEX_HOME/statusline/statusline.sh ]]
CODEX_HOME="$work/empty" "$root/install.sh"
CODEX_HOME="$work/empty" "$work/empty/statusline/uninstall.sh"
if grep -Eq 'status_line_provider|tui_extensions_statusline|codex-statusline' "$work/empty/config.toml"; then
  printf 'Managed settings were left behind\n' >&2
  exit 1
fi
printf 'All statusline tests passed.\n'
