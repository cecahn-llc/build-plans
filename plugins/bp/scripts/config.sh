#!/usr/bin/env bash
# Emit the per-user config as `export CC_*` lines. Source it:
#   eval "$(.../config.sh)"
#
# This is the one file that decouples the pack from any single machine: the
# command bodies ship inside the plugin (referenced via $CLAUDE_PLUGIN_ROOT);
# the *data* — which projects exist, where docs go, the idea-backlog repo —
# comes from here, so every coworker keeps their own without forking commands.
#
# Config path: $CC_CONFIG, else ~/.claude/cc.config.json
# Fields (all optional but registry is required by target.sh):
#   registry         path to the project registry json  (~ expanded)
#   hub_repo         owner/name of the idea-backlog repo (commission/new-project)
#   doc_root         where explorations and lasting project docs are written (~ expanded)
#   default_profile  profile for repos the registry doesn't pin (default: personal)
#   ssh_remote_host  optional; Remote-SSH host for `open --make-launchers`. Absent = local mode.
#   capabilities     optional; what this machine has switched on. Every key absent = off, so a
#                    command never assumes a service it wasn't told about:
#     .screenshots     r2 | local | none (default local) — where /bp:review's browser shots go: uploaded
#                      to R2 (the repo's R2_* env), kept on disk and named by path, or not taken.
#     .previews        cloudflare | none (default none) — a per-plan preview (plan-env.sh); also needs
#                      the repo's registry `environments` block. none = sprints merge to the plan's
#                      branch and testing is the builder's own (a local port, a tunnel, a pull).
#     .remote_control  true | false (default false) — sprints run as Remote Control threads, or as
#                      plain tmux sessions the builder attaches to (rc-launch.sh --plain).
#                    Exported as CC_SCREENSHOTS, CC_PREVIEWS, CC_REMOTE_CONTROL (1|0). An unknown value
#                    warns once on stderr and falls back to the default.
#   plans.state_dir  optional; where the plan runner (plan-execute.sh) keeps its state files (~ expanded;
#                    absent = the runner's default, ${CLAUDE_CONFIG_DIR:-~/.claude}/cc-plans).
#   plans.env_file   optional; the .env plan-env.sh reads a plan preview's Cloudflare token from when it
#                    isn't in the environment (~ expanded; absent = the environment only). Previews are
#                    optional — only a registry `environments` block uses this.
# An already-exported CC_REGISTRY is kept: an explicit environment wins over the file.
set -euo pipefail

CONFIG="${CC_CONFIG:-$HOME/.claude/cc.config.json}"
if [ ! -f "$CONFIG" ]; then
  cat >&2 <<EOF
config.sh: no config at $CONFIG
Create it (copy the example config that came with your install), e.g.:
  {
    "registry": "~/.claude/cc/registry.json",
    "hub_repo": "owner/your-hub-repo",
    "doc_root": "~/notes/Dev",
    "default_profile": "personal"
  }
EOF
  exit 1
fi

command -v jq >/dev/null 2>&1 || { echo "config.sh: jq is required but not installed" >&2; exit 1; }

# ~ / ~/path expansion (config files can't expand it themselves)
expand() {
  case "$1" in
    "~")    printf '%s' "$HOME" ;;
    "~/"*)  printf '%s' "$HOME/${1#\~/}" ;;
    *)      printf '%s' "$1" ;;
  esac
}

reg="$(jq -r '.registry // ""'           "$CONFIG")"
hub="$(jq -r '.hub_repo // ""'           "$CONFIG")"
doc="$(jq -r '.doc_root // ""'           "$CONFIG")"
prof="$(jq -r '.default_profile // "personal"' "$CONFIG")"
sshhost="$(jq -r '.ssh_remote_host // ""'  "$CONFIG")"
planstate="$(jq -r '.plans.state_dir // ""' "$CONFIG")"
planenv="$(jq -r '.plans.env_file // ""' "$CONFIG")"
# `objects` drops a capabilities value that isn't an object, so a bad shape falls back instead of failing jq.
shots="$(jq -r '(.capabilities | objects | .screenshots) // "local"' "$CONFIG")"
previews="$(jq -r '(.capabilities | objects | .previews) // "none"' "$CONFIG")"
rcon="$(jq -r '(.capabilities | objects | .remote_control) // false' "$CONFIG")"
case "$shots"    in r2|local|none) ;; *) echo "config.sh: capabilities.screenshots '$shots' unknown (r2|local|none) — using local" >&2; shots=local ;; esac
case "$previews" in cloudflare|none) ;; *) echo "config.sh: capabilities.previews '$previews' unknown (cloudflare|none) — using none" >&2; previews=none ;; esac
case "$rcon"     in true) rcon=1 ;; false) rcon=0 ;; *) echo "config.sh: capabilities.remote_control '$rcon' unknown (true|false) — using false" >&2; rcon=0 ;; esac

printf 'export CC_REGISTRY=%q\n'        "${CC_REGISTRY:-$(expand "$reg")}"
printf 'export CC_HUB_REPO=%q\n'        "$hub"
printf 'export CC_DOC_ROOT=%q\n'        "$(expand "$doc")"
printf 'export CC_DEFAULT_PROFILE=%q\n' "$prof"
printf 'export CC_SSH_REMOTE_HOST=%q\n' "$sshhost"
printf 'export CC_PLAN_STATE_DIR=%q\n' "$(expand "$planstate")"
printf 'export CC_PLAN_ENV_FILE=%q\n' "$(expand "$planenv")"
printf 'export CC_SCREENSHOTS=%q\n'    "$shots"
printf 'export CC_PREVIEWS=%q\n'       "$previews"
printf 'export CC_REMOTE_CONTROL=%q\n' "$rcon"
