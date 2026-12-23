#!/usr/bin/env bash
# archsync - keep the arch-config and herdr-config repos in sync across machines.
#
# The .zshrc hook runs `archsync check` at session start: it fetches origin at
# most once every ARCHSYNC_TTL_HOURS, then reports whether the local main branch
# is behind / ahead / diverged / dirty. If behind, it offers to pull.
#
# Run with no arguments to print help.  See `archsync help`.

set -euo pipefail

# name=path pairs. A repo that is not cloned on this machine is skipped.
# ARCHSYNC_REPO (one path) keeps the old single-repo behavior.
if [[ -n "${ARCHSYNC_REPO:-}" ]]; then
  REPOS="${ARCHSYNC_REPOS:-$(basename "$ARCHSYNC_REPO")=$ARCHSYNC_REPO}"
else
  REPOS="${ARCHSYNC_REPOS:-arch-config=$HOME/.config/arch-config herdr-config=$HOME/.config/herdr-app}"
fi
TTL_HOURS="${ARCHSYNC_TTL_HOURS:-4}"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/archsync"
BRANCH="main"
NAME=""; REPO=""; STAMP=""

# select one entry of REPOS; arch-config keeps the old stamp file name
_use() {
  NAME="${1%%=*}"; REPO="${1#*=}"
  if [[ "$NAME" == arch-config ]]; then STAMP="$CACHE_DIR/last-fetch"; else STAMP="$CACHE_DIR/last-fetch-$NAME"; fi
}

# run a command for each repo; a missing repo is skipped (quietly for check)
_each() {
  local entry rc=0
  for entry in $REPOS; do
    _use "$entry"
    if [[ ! -d "$REPO/.git" ]]; then
      [[ "$1" == cmd_check ]] || printf 'archsync: %s (%s) is not a git repo, skipped\n' "$NAME" "$REPO" >&2
      continue
    fi
    "$@" || rc=1
  done
  return $rc
}

c_reset=$'\e[0m'; c_dim=$'\e[2m'; c_yellow=$'\e[33m'; c_green=$'\e[32m'; c_red=$'\e[31m'

_git() { git -C "$REPO" "$@"; }

# short hostname without depending on the `hostname` binary (not in the
# Arch base install; `inetutils`). Falls back through $HOST / $HOSTNAME.
_hostname() {
  local n="${HOST:-${HOSTNAME:-}}"
  [[ -n "$n" ]] || n="$(uname -n)"
  printf '%s' "${n%%.*}"
}

# true if $STAMP is missing or older than TTL_HOURS
_fetch_is_stale() {
  [[ -f "$STAMP" ]] || return 0
  local age_limit=$(( TTL_HOURS * 3600 ))
  local mtime now
  mtime=$(stat -c %Y "$STAMP" 2>/dev/null || echo 0)
  now=$(date +%s)
  (( now - mtime >= age_limit ))
}

_do_fetch() {
  mkdir -p "$CACHE_DIR"
  if _git fetch --quiet origin 2>/dev/null; then
    touch "$STAMP"
    return 0
  fi
  # network down / no auth: don't nag, just skip. Leave stamp so we retry next TTL.
  return 1
}

# echoes one of: uptodate | ahead <n> | behind <n> | diverged <a> <b>
_branch_state() {
  local counts ahead behind
  # left = local ahead, right = local behind
  counts=$(_git rev-list --left-right --count "${BRANCH}...origin/${BRANCH}" 2>/dev/null) || {
    echo "unknown"; return
  }
  ahead=${counts%%$'\t'*}
  behind=${counts##*$'\t'}
  if (( ahead == 0 && behind == 0 )); then echo "uptodate"
  elif (( behind == 0 )); then echo "ahead $ahead"
  elif (( ahead == 0 )); then echo "behind $behind"
  else echo "diverged $ahead $behind"
  fi
}

_is_dirty() { [[ -n "$(_git status --porcelain 2>/dev/null)" ]]; }

_report() {
  local state="$1" dirty_note=""
  _is_dirty && dirty_note=" ${c_yellow}●${c_reset} uncommitted changes"
  case "$state" in
    uptodate)
      # stay quiet unless dirty - no news is good news at session start
      [[ -n "$dirty_note" ]] && printf '%s:%s\n' "$NAME" "$dirty_note"
      ;;
    ahead\ *)
      printf '%s: %s↑ %s to push%s%s\n' "$NAME" "$c_dim" "${state#ahead }" "$c_reset" "$dirty_note"
      ;;
    behind\ *)
      printf '%s: %s↓ %s behind origin%s%s\n' "$NAME" "$c_yellow" "${state#behind }" "$c_reset" "$dirty_note"
      ;;
    diverged\ *)
      local a b; read -r _ a b <<<"$state"
      printf '%s: %s⇅ diverged (%s local, %s remote)%s%s\n' "$NAME" "$c_red" "$a" "$b" "$c_reset" "$dirty_note"
      ;;
    unknown)
      printf '%s: %s? cannot compare to origin%s\n' "$NAME" "$c_dim" "$c_reset"
      ;;
  esac
}

# true when an uncommitted file is also changed by commits on either side of FETCH_HEAD
_dirty_overlaps_branches() {
  _is_dirty || return 1
  local dirty_files branch_files
  dirty_files=$(_git status --porcelain | cut -c4- | sort)
  branch_files=$({ _git diff --name-only HEAD...FETCH_HEAD; _git diff --name-only FETCH_HEAD...HEAD; } | sort -u)
  [[ -n "$(comm -12 <(printf '%s\n' "$dirty_files") <(printf '%s\n' "$branch_files"))" ]]
}

_pull() {
  _git fetch --quiet origin "$BRANCH" || { printf '%s✗ fetch failed%s\n' "$c_red" "$c_reset"; return 1; }
  if _dirty_overlaps_branches; then
    printf '%sUncommitted edits touch files that differ on origin - commit or stash first, then: archsync pull%s\n' "$c_yellow" "$c_reset"
    return 1
  fi
  # rebase first: fast-forwards when behind, replays local commits when diverged;
  # autostash carries non-overlapping uncommitted edits across
  if _git rebase --autostash --quiet FETCH_HEAD; then
    printf '%s✓ %s: pulled%s\n' "$c_green" "$NAME" "$c_reset"
    [[ "$NAME" == arch-config ]] && printf '  dotfiles/system may have changed - run: dcli sync  (and scripts/dotfiles-deploy.sh)\n'
    return 0
  fi
  _git rebase --abort 2>/dev/null
  printf '%s✗ rebase failed - aborted, nothing changed. Resolve manually in %s%s\n' "$c_red" "$REPO" "$c_reset"
  return 1
}

cmd_check() {
  _fetch_is_stale && _do_fetch || true
  local state; state=$(_branch_state)
  _report "$state"
  # only prompt when there's an action AND we have a terminal
  [[ -t 0 && -t 1 ]] || return 0
  local ans
  case "$state" in
    behind\ *|diverged\ *)
      printf '%s: pull now? [y/N] ' "$NAME"
      read -r ans
      [[ "$ans" == [yY]* ]] && _pull || true ;;
    ahead\ *)
      _is_dirty && return 0   # commit first; don't nag mid-work
      printf '%s: push now? [y/N] ' "$NAME"
      read -r ans
      [[ "$ans" == [yY]* ]] && _push || true ;;
  esac
}

cmd_status() {
  local state; state=$(_branch_state)
  printf '%s\nrepo:   %s\n' "$NAME" "$REPO"
  printf 'branch: %s vs origin/%s -> %s\n' "$BRANCH" "$BRANCH" "$state"
  _is_dirty && printf 'tree:   dirty\n' || printf 'tree:   clean\n'
  if [[ -f "$STAMP" ]]; then
    printf 'fetch:  last %s\n' "$(date -d "@$(stat -c %Y "$STAMP")" '+%Y-%m-%d %H:%M')"
  else
    printf 'fetch:  never\n'
  fi
}

_push() {
  local state; state=$(_branch_state)
  case "$state" in
    ahead\ *)
      if _git push --quiet origin "$BRANCH"; then
        printf '%s✓ %s: pushed %s commit(s)%s\n' "$c_green" "$NAME" "${state#ahead }" "$c_reset"
        return 0
      fi
      printf '%s✗ push failed%s\n' "$c_red" "$c_reset"; return 1 ;;
    uptodate)  printf '%s: nothing to push\n' "$NAME" ;;
    behind\ *) printf '%sbehind origin - pull first: archsync pull%s\n' "$c_yellow" "$c_reset"; return 1 ;;
    diverged\ *) printf '%sdiverged - resolve manually in %s%s\n' "$c_red" "$REPO" "$c_reset"; return 1 ;;
    *) printf '%scannot compare to origin%s\n' "$c_dim" "$c_reset"; return 1 ;;
  esac
}

cmd_fetch() { _do_fetch && printf '%s: fetched\n' "$NAME" || { printf '%s: fetch failed\n' "$NAME" >&2; return 1; }; }
cmd_pull()  { _do_fetch || true; _pull; }
cmd_push()  { _do_fetch || true; _push; }

# stage everything, commit, push. arg = commit message (optional).
cmd_sync() {
  _do_fetch || true
  local state; state=$(_branch_state)
  case "$state" in
    behind\ *|diverged\ *)
      printf '%s%s - pulling first%s\n' "$c_yellow" "$state" "$c_reset"
      _pull || return 1 ;;
  esac
  if _is_dirty; then
    local msg="${1:-sync $(_hostname) $(date '+%Y-%m-%d %H:%M')}"
    _git add -A
    _git commit -q -m "$msg" || { printf 'commit failed\n' >&2; return 1; }
    printf '%s✓ %s committed:%s %s\n' "$c_green" "$NAME" "$c_reset" "$msg"
  fi
  _push
}

selftest() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "${tmp:-}"' EXIT
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  local pass=0 fail=0
  _ok()   { printf '  ok   %s\n' "$1"; pass=$((pass+1)); }
  _bad()  { printf '  FAIL %s\n' "$1"; fail=$((fail+1)); }

  # bare origin + two clones
  git init -q --bare "$tmp/origin.git"
  git clone -q "$tmp/origin.git" "$tmp/a"
  git -C "$tmp/a" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  git -C "$tmp/a" branch -M main
  git -C "$tmp/a" push -q -u origin main
  git clone -q "$tmp/origin.git" "$tmp/b"
  git -C "$tmp/b" checkout -q -B main origin/main

  REPO="$tmp/b"; CACHE_DIR="$tmp/cache"; STAMP="$CACHE_DIR/last-fetch"; mkdir -p "$CACHE_DIR"

  # 1. in sync
  _do_fetch >/dev/null
  [[ "$(_branch_state)" == uptodate ]] && _ok "detects uptodate" || _bad "uptodate: got '$(_branch_state)'"

  # 2. origin moves ahead -> local behind
  git -C "$tmp/a" -c user.email=t@t -c user.name=t commit -q --allow-empty -m remote1
  git -C "$tmp/a" push -q origin main
  _do_fetch >/dev/null
  [[ "$(_branch_state)" == "behind 1" ]] && _ok "detects behind" || _bad "behind: got '$(_branch_state)'"

  # 3. pull fast-forwards
  _pull >/dev/null
  [[ "$(_branch_state)" == uptodate ]] && _ok "pull ff resolves behind" || _bad "post-pull: got '$(_branch_state)'"

  # 4. local commit -> ahead
  git -C "$tmp/b" -c user.email=t@t -c user.name=t commit -q --allow-empty -m local1
  [[ "$(_branch_state)" == "ahead 1" ]] && _ok "detects ahead" || _bad "ahead: got '$(_branch_state)'"

  # 4b. push resolves ahead
  _push >/dev/null
  [[ "$(_branch_state)" == uptodate ]] && _ok "push resolves ahead" || _bad "post-push: got '$(_branch_state)'"

  # 5. both sides move -> diverged
  git -C "$tmp/a" pull -q --ff-only origin main
  git -C "$tmp/a" -c user.email=t@t -c user.name=t commit -q --allow-empty -m remote2
  git -C "$tmp/a" push -q origin main
  git -C "$tmp/b" -c user.email=t@t -c user.name=t commit -q --allow-empty -m local2
  _do_fetch >/dev/null
  case "$(_branch_state)" in diverged\ 1\ 1) _ok "detects diverged" ;; *) _bad "diverged: got '$(_branch_state)'" ;; esac
  # push refuses when diverged
  _push >/dev/null 2>&1 && _bad "push should refuse when diverged" || _ok "push refuses when diverged"

  # 6. dirty tree detected
  echo x > "$tmp/b/dirtyfile"
  _is_dirty && _ok "detects dirty tree" || _bad "dirty tree not detected"

  # 6b. sync: commit dirty tree + push (b is at 'diverged' here -> reset to origin first)
  git -C "$tmp/b" reset -q --hard origin/main
  echo change > "$tmp/b/newfile"
  cmd_sync "test sync msg" >/dev/null 2>&1
  if [[ "$(_branch_state)" == uptodate ]] && ! _is_dirty \
     && [[ "$(git -C "$tmp/b" log -1 --pretty=%s)" == "test sync msg" ]]; then
    _ok "sync commits + pushes dirty tree"
  else
    _bad "sync: state='$(_branch_state)' dirty=$(_is_dirty && echo y || echo n)"
  fi

  # 6c. sync pulls automatically when behind, then commits and pushes
  git -C "$tmp/a" pull -q --ff-only origin main
  git -C "$tmp/a" -c user.email=t@t -c user.name=t commit -q --allow-empty -m remote3
  git -C "$tmp/a" push -q origin main
  echo x >> "$tmp/b/newfile"
  if cmd_sync >/dev/null 2>&1 && [[ "$(_branch_state)" == uptodate ]] && ! _is_dirty; then
    _ok "sync auto-pulls when behind"
  else
    _bad "sync behind: state='$(_branch_state)'"
  fi
  # 6d. pull works on a dirty tree when edits do not overlap the incoming files
  git -C "$tmp/a" pull -q --ff-only origin main
  git -C "$tmp/a" -c user.email=t@t -c user.name=t commit -q --allow-empty -m remote5
  git -C "$tmp/a" push -q origin main
  _do_fetch >/dev/null
  echo y >> "$tmp/b/newfile"
  _pull >/dev/null 2>&1
  if [[ "$(_branch_state)" == uptodate ]] && grep -q y "$tmp/b/newfile"; then
    _ok "pull ff on dirty tree keeps local edits"
  else
    _bad "dirty pull: state='$(_branch_state)'"
  fi

  # 6e. pull refuses when local edits overlap the incoming files
  git -C "$tmp/a" pull -q --ff-only origin main
  echo remote > "$tmp/a/newfile"
  git -C "$tmp/a" -c user.email=t@t -c user.name=t commit -q -am remote4
  git -C "$tmp/a" push -q origin main
  _do_fetch >/dev/null
  _pull >/dev/null 2>&1 && _bad "pull should refuse on overlapping edits" || _ok "pull refuses on overlapping edits"
  git -C "$tmp/b" checkout -q -- newfile  # clean up for later tests

  # 7. fetch throttle: fresh stamp -> stale check false
  touch "$STAMP"
  _fetch_is_stale && _bad "fresh stamp reported stale" || _ok "throttle: fresh stamp skips fetch"
  # old stamp -> stale
  touch -d '10 hours ago' "$STAMP"
  _fetch_is_stale && _ok "throttle: old stamp triggers fetch" || _bad "old stamp not stale"

  printf '\n%d passed, %d failed\n' "$pass" "$fail"
  [[ $fail -eq 0 ]]
}

cmd_help() {
  cat <<EOF
archsync - keep these repos in sync across machines (a repo that is not
cloned here is skipped):
$(for e in $REPOS; do printf '  %s  %s\n' "${e%%=*}" "${e#*=}"; done)

usage: archsync [command] [args]

commands:
  help              show this help (default when no command is given)
  check             fetch (throttled to once / ${TTL_HOURS}h) + report; prompt
                    to pull or push when there's something to do
  status            report only - no network, no prompt
  fetch             force a fetch now, ignoring the throttle
  pull              fetch + fast-forward pull now
  push              fetch + push local commits now
  sync [msg]        stage all + commit + push in one go
                    (pulls first if the branch is behind / diverged)
  --selftest        run the built-in tests

env:
  ARCHSYNC_REPOS        name=path list   (default: arch-config and herdr-config)
  ARCHSYNC_REPO         one repo path, instead of the list
  ARCHSYNC_TTL_HOURS    fetch throttle   (default: 4)

The .zshrc session hook runs \`archsync check\`.
EOF
}

main() {
  case "${1:-help}" in
    help|-h|--help) cmd_help ;;
    check)       _each cmd_check ;;
    status)      _each cmd_status ;;
    fetch)       _each cmd_fetch ;;
    pull)        _each cmd_pull ;;
    push)        _each cmd_push ;;
    sync)        shift; _each cmd_sync "$@" ;;
    --selftest)  selftest ;;
    *) printf 'archsync: unknown command %s (try: archsync help)\n' "$1" >&2; return 2 ;;
  esac
}

main "$@"
