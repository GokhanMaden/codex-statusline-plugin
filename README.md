# Codex Statusline

A custom footer for Codex CLI on macOS. It shows the model and reasoning level,
five-hour and weekly usage with reset countdowns, context usage, the working
directory, and Git status. A purple `think` label appears while Codex
reports that state.

![Codex Statusline in the terminal with sample usage data](docs/screenshot.png)

The footer groups model and limits separately from context and workspace details.
Codex 0.173.0 displays the footer on one line and truncates it with an ellipsis
in narrow terminals. Paths under your home directory start with `~`.
Context and quota indicators turn yellow at 50% and red at 80%.
The model name is bold. Middle dots, quota window labels, and reset countdowns
are gray. Paths are blue, clean branches are cyan, and dirty branches are yellow.
The context bar appears when Codex reports a measurement for the thread.
In Git repositories, `*` marks tracked changes and `↑n` or `↓n` shows how far
the current branch is ahead of or behind its upstream.

## Requirements

- macOS with Bash and [Codex CLI](https://github.com/openai/codex). Version 0.173.0
  is the tested baseline.
- `jq` on your `PATH` (`brew install jq` if needed).
- Git is optional.

This uses the experimental Custom status line MCP provider in Codex. The local
provider receives the displayed thread's snapshot through MCP and returns a
colored UI tree.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/GokhanMaden/codex-statusline-plugin/main/install.sh | bash
```

You can also clone the repository and run `./install.sh`. Restart Codex after
installation. If the footer falls back to the built-in view, use `/statusline`
to select **Codex Statusline** and press F2 to inspect any provider error.

The installer registers the provider and enables its feature flag using Codex's
TOML editor. It installs files in `$CODEX_HOME/statusline/` and keeps the first
`config.toml.statusline-backup` next to `config.toml`. `CODEX_HOME` defaults to
`~/.codex`. An existing footer selection or conflicting MCP registration requires
confirmation. In a non-interactive environment, set
`CODEX_STATUSLINE_FORCE=1` on the Bash side of the pipe to confirm replacement.

## Settings

| Environment variable | Default | Effect |
| --- | --- | --- |
| `CODEX_HOME` | `~/.codex` | Codex configuration and installation directory |
| `CODEX_STATUSLINE_GIT_TTL` | `5` | Git cache lifetime in seconds. Use `0` to disable caching. |
| `CODEX_STATUSLINE_NOW` | Current time | Unix time in seconds for deterministic countdowns in tests |

Export runtime settings before starting Codex so the MCP process inherits them.

## Uninstall

```sh
"${CODEX_HOME:-$HOME/.codex}/statusline/uninstall.sh"
```

The uninstaller restores the previous values of the keys still managed by this
installation and removes its scripts. The first config backup is retained.
Restart Codex to reload your settings.

## Tests

Run `test/run.sh`. Tests use temporary Codex homes and Git repositories and
compare plain labels and UI tree colors against fixtures in `test/expected/`.

## License

[MIT](LICENSE)
