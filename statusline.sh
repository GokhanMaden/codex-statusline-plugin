#!/usr/bin/env bash
# Newline-delimited MCP over stdio. Keep stdout reserved for JSON-RPC.
set -u

command -v jq >/dev/null 2>&1 || { printf 'statusline: install jq with brew install jq\n' >&2; exit 1; }

# Git runs after jq extracts the cwd. The marker is the last leaf of the UI tree.
marker='__CODEX_STATUSLINE_GIT__'
git_enabled=0
command -v git >/dev/null 2>&1 && git_enabled=1
git_ttl=${CODEX_STATUSLINE_GIT_TTL:-5}
[[ $git_ttl =~ ^[0-9]{1,6}$ ]] || git_ttl=5
git_ttl=$((10#$git_ttl))
cached_dir=''
cached_at=0
git_label=''
git_color='cyan'

git_status() {
  local dir=$1 now=$2 status line branch='' oid='' dirty='' ahead=0 behind=0
  if [[ $dir == "$cached_dir" ]] && (( now >= cached_at && now - cached_at < git_ttl )); then
    return
  fi
  cached_dir=$dir
  cached_at=$now
  git_label=''
  git_color='cyan'
  [[ $dir == /* ]] || return
  status=$(git -C "$dir" --no-optional-locks status --porcelain=v2 --branch --untracked-files=no 2>/dev/null) || return
  while IFS= read -r line; do
    case $line in
      '# branch.head '*) branch=${line#'# branch.head '} ;;
      '# branch.oid '*) oid=${line#'# branch.oid '} ;;
      '# branch.ab '*)
        ahead=${line#'# branch.ab +'}
        ahead=${ahead%% *}
        behind=${line##* -}
        ;;
      '#'*) ;;
      *) dirty='*' ;;
    esac
  done <<< "$status"
  [[ -n $branch ]] || return
  [[ $branch != '(detached)' ]] || branch="@${oid:0:7}"
  git_label="⎇ ${branch:0:120}$dirty"
  [[ -z $dirty ]] || git_color=yellow
  [[ $ahead == 0 ]] || git_label="$git_label ↑$ahead"
  [[ $behind == 0 ]] || git_label="$git_label ↓$behind"
}

while IFS= read -r request || [[ -n $request ]]; do
  {
    if ! IFS= read -r -d '' cwd ||
      ! IFS= read -r now ||
      ! IFS= read -r reply; then
      continue
    fi
  } < <(printf '%s\n' "$request" | jq -Rr --arg marker "$marker" --argjson git "$git_enabled" '
    def uri: "ui://codex-statusline/footer";
    def safe:
      if type == "string" then
        explode | map(select(. >= 32 and (. < 127 or . >= 160))) | .[:240] | implode
      else null end;
    def span($color; $text): {type:"text",props:{color:$color},children:[$text]};
    def muted($text): span("#808080"; $text);
    def separator: muted("·");
    def group($children):
      {type:"row",props:{gap:1,wrap:"wrap"},children:[
        $children | to_entries[] | (if .key > 0 then separator else empty end), .value
      ]};
    def cwd_label:
      (env.HOME // "" | rtrimstr("/")) as $home
      | strings | select(length > 0)
      | if $home != "" and . == $home then "~"
        elif $home != "" and startswith($home + "/") then "~" + ltrimstr($home)
        else . end
      | safe;
    def level: if . >= 80 then "red" elif . >= 50 then "yellow" else "green" end;
    def clock: ((env.CODEX_STATUSLINE_NOW | tonumber?) // now) | floor;
    def duration:
      [((. / 86400) | floor), ((. / 3600 | floor) % 24), ((. / 60 | floor) % 60)]
      | if .[0] > 0 then "\(.[0])d\(.[1])h"
        elif .[1] > 0 then "\(.[1])h\(("0" + (.[2] | tostring))[-2:])m"
        else "\(.[2])m" end;
    def limit($minutes; $label; $now):
      first(.[]? | select(.limit_id == "codex") | (.primary_limit,.secondary_limit)
        | select(.window_minutes == $minutes and (.used_percent | type) == "number"))
      | {type:"text",children:[
          muted($label + " "),
          span((.used_percent | level); "\(.used_percent * 10 | round / 10)%"),
          (if (.resets_at | type) == "number" then
            muted(" ↻\([.resets_at - $now, 0] | max | duration)")
           else empty end)
        ]};
    def footer($now):
      .thread as $thread
      | (($thread.workspace.cwd | cwd_label) // null) as $cwd
      | group([
        group([
          (span("primary"; (($thread.model.display_name | safe) // ($thread.model.id | safe) // "Codex"))
          | .props.weight = "bold"),
          (($thread.model.reasoning_level | safe | select(. != "")) // empty | span("primary"; .)),
          (if $thread.agent.state == "thinking" then span("magenta"; "think") else empty end),
          (.account.rate_limits | limit(300; "5h"; $now)),
          (.account.rate_limits | limit(10080; "7d"; $now))
        ]),
        ([
          ($thread.usage.context.used_percentage | numbers | round
            | . as $used | ([$used,0] | max | [.,100] | min) as $bounded
            | ((($bounded + 5) / 10 | floor) | if . == 0 and $bounded > 0 then 1 else . end) as $filled
            | span(($bounded | level); "█" * $filled + "░" * (10 - $filled) + " \($used)%")),
          ($cwd // empty | span("blue"; .)),
          (if $git == 1 and ($thread.workspace.cwd | strings | startswith("/")) == true
           then span("cyan"; $marker) else empty end)
        ] | select(length > 0) | group(.))
      ]);
    def tool: {name:"statusline",title:"Codex Statusline",description:"Display the current Codex session in the footer.",
      inputSchema:{type:"object",properties:{}},
      _meta:{"openai/ui":{entrypoints:[{type:"statusline",resourceUri:uri}]}}};
    def result($now):
      .params as $p
      | if .method == "initialize" then
          {protocolVersion:"2025-06-18",capabilities:{tools:{},resources:{}},serverInfo:{name:"codex-statusline",version:"0.1.0"}}
        elif .method == "ping" then {}
        elif .method == "tools/list" then {tools:[tool]}
        elif .method == "tools/call" and $p.name == "statusline" then
          {content:[{type:"text",text:("Statusline resource: " + uri)}]}
        elif .method == "resources/list" then {resources:[{name:"footer",uri:uri,mimeType:"application/json"}]}
        elif .method == "resources/templates/list" then {resourceTemplates:[]}
        elif .method == "resources/read" and $p.uri == uri then
          {contents:[{uri:uri,mimeType:"application/json",
            text:($p._meta["com.openai/codex-statusline-state"] | footer($now) | tojson)}]}
        elif .method == "resources/read" or .method == "tools/call" then error(-32602)
        else error(-32601) end;
    def failure($id): {id:$id,error:{code:.,message:(
      {"-32700":"Parse error","-32600":"Invalid request","-32601":"Method not found","-32602":"Invalid parameters"}[tostring]
      // "Internal error")}};
    clock as $now
    | try fromjson catch {parse_error:true}
    | if type == "object" and (.method | type) == "string" and (has("id") | not) then empty else . end
    | (if type == "object" then .id else null end) as $id
    | ((try (select(type == "object" and .method == "resources/read" and .params.uri == uri)
         | .params._meta["com.openai/codex-statusline-state"].thread.workspace.cwd
         | strings | select(contains("\u0000") | not)) catch empty) // "")
      + "\u0000" + ($now | tostring) + "\n" +
      ((if type == "object" and .parse_error == true then -32700 | failure(null)
        elif type != "object" or (.method | type) != "string" then -32600 | failure($id)
        elif .params != null and (.params | type) != "object" then -32602 | failure($id)
        else try {id:$id,result:result($now)} catch (if type == "number" then . else -32603 end | failure($id))
        end | . + {jsonrpc:"2.0"}) | tojson)
  ')
  if [[ $git_enabled == 1 && $reply == *"$marker"* && $reply == *'"contents":['* ]]; then
    git_status "$cwd" "$now"
    before=${reply%"$marker"*}
    after=${reply#"$before$marker"}
    if [[ -z $git_label ]]; then
      # Drop the Git span with its separator when there is no branch.
      prefix=',{\"type\":\"text\",\"props\":{\"color\":\"#808080\"},\"children\":[\"·\"]},{\"type\":\"text\",\"props\":{\"color\":\"cyan\"},\"children\":[\"'
      before=${before%"$prefix"}
      suffix='\"]}'
      after=${after#"$suffix"}
    else
      if [[ $git_color == yellow ]]; then
        color_suffix='\"cyan\"},\"children\":[\"'
        yellow_suffix='\"yellow\"},\"children\":[\"'
        before=${before%"$color_suffix"}$yellow_suffix
      fi
      # The branch is a JSON string inside the JSON-RPC text string.
      escaped=${git_label//\\/\\\\}
      escaped=${escaped//\"/\\\"}
      escaped=${escaped//\\/\\\\}
      escaped=${escaped//\"/\\\"}
      before=$before$escaped
    fi
    reply=$before$after
  fi
  printf '%s\n' "$reply"
done
