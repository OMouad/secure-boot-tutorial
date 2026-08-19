#!/usr/bin/env bash
# timeout-group.sh - deliberately small lifecycle for the one interactive QEMU lab.
#
# GNU timeout leads a new process group, but backgrounding a shell FUNCTION makes $! name the
# wrapper, which can die while the group lives on. Start the resolved executable directly; treat a
# missing owner OR group as unsafe. Deliberately no ps/pgrep//proc/setsid/bash-4 features.

SBT_TG_READY=READY
SBT_TG_PID=""
SBT_TG_TIMEOUT=""
SBT_TG_STATE=READY

sbt_timeout_resolve(){
  local p=""
  p="$(type -P gtimeout 2>/dev/null || :)"
  [ -n "$p" ] || p="$(type -P timeout 2>/dev/null || :)"
  [ -n "$p" ] || { echo "FATAL: GNU timeout/gtimeout is not on PATH" >&2; return 1; }
  "$p" --version >/dev/null 2>&1 || { echo "FATAL: $p is not GNU timeout (--version failed)" >&2; return 1; }
  SBT_TG_TIMEOUT="$p"
}

_sbt_tg_pid(){ case "$1" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }
_sbt_tg_owner_and_group(){
  _sbt_tg_pid "$SBT_TG_PID" || return 1
  kill -0 "$SBT_TG_PID" 2>/dev/null || return 1
  kill -0 -- "-$SBT_TG_PID" 2>/dev/null || return 1
}
sbt_tg_alive(){ [ "$SBT_TG_STATE" = OWNED ] && _sbt_tg_owner_and_group; }

# $1 duration, rest is the direct QEMU command. Launch only: FIFO readers cannot exec until a
# writer opens, so ownership is claimed afterwards.
sbt_tg_start(){
  [ "$SBT_TG_STATE" = READY ] || return 1
  sbt_timeout_resolve || { SBT_TG_STATE=STOPPED_UNSAFE; return 1; }
  SBT_TG_STATE=STARTING_UNOWNED
  # Redirections sit on the async executable, not the function: a function-level FIFO redirection
  # would block before timeout becomes the reader.
  local in="${SBT_TG_STDIN:-/dev/null}" log="${SBT_TG_LOG:-}"
  if [ -n "$log" ]; then
    "$SBT_TG_TIMEOUT" --kill-after=2s "$@" <"$in" >"$log" 2>&1 &
  else
    "$SBT_TG_TIMEOUT" --kill-after=2s "$@" <"$in" &
  fi
  SBT_TG_PID=$!
  return 0
}

# Called after the parent has opened fd 9. This is the only READY-to-OWNED transition.
sbt_tg_claim(){
  [ "$SBT_TG_STATE" = STARTING_UNOWNED ] || return 1
  # setpgid happens inside timeout after fork/exec; wait out that launch window before trusting
  # the group, and before the caller opens the FIFO writer.
  local i=0
  while [ "$i" -lt 50 ]; do
    if _sbt_tg_owner_and_group; then SBT_TG_STATE=OWNED; return 0; fi
    kill -0 "$SBT_TG_PID" 2>/dev/null || break
    sleep 0.01; i=$((i+1))
  done
  # Keep STARTING_UNOWNED until the caller finalizes: STOPPED_UNSAFE here would make the finalizer
  # skip the one known direct PID - the exact leak this state prevents.
  return 1
}

# Caller closes its FIFO writer first. Success only after BOTH the child and its group are absent.
sbt_tg_stop(){
  case "$SBT_TG_STATE" in
    STOPPED_SAFE) return 0 ;;
    STOPPED_UNSAFE) return 1 ;;
    OWNED) ;;
    STARTING_UNOWNED)
      # Launch-window failure: only the direct child PID may be addressed; never signal an unproved group.
      SBT_TG_STATE=STOPPING
      if _sbt_tg_pid "$SBT_TG_PID" && kill -0 "$SBT_TG_PID" 2>/dev/null; then
        kill -TERM "$SBT_TG_PID" 2>/dev/null || :
        while kill -0 "$SBT_TG_PID" 2>/dev/null; do wait "$SBT_TG_PID" 2>/dev/null || :; done
      fi
      SBT_TG_STATE=STOPPED_UNSAFE
      return 1 ;;
    *) SBT_TG_STATE=STOPPED_UNSAFE; return 1 ;;
  esac
  SBT_TG_STATE=STOPPING
  if ! _sbt_tg_owner_and_group; then
    SBT_TG_STATE=STOPPED_UNSAFE
    return 1
  fi
  # Signal the timeout owner, not the numeric group: killing the group can kill timeout before it
  # reaps a TERM-ignoring descendant, leaving a zombie group nobody can safely address.
  kill -TERM "$SBT_TG_PID" 2>/dev/null || { SBT_TG_STATE=STOPPED_UNSAFE; return 1; }
  while :; do
    wait "$SBT_TG_PID" 2>/dev/null; _sbt_tg_wait_rc=$?
    kill -0 "$SBT_TG_PID" 2>/dev/null || break
    # A trapped/interrupted wait did not reap the direct child; wait again, never re-signal.
  done
  # The reaped child can precede its group entry's disappearance; let the handoff settle, unsignalled.
  _sbt_tg_group_wait=0
  while kill -0 -- "-$SBT_TG_PID" 2>/dev/null && [ "$_sbt_tg_group_wait" -lt 200 ]; do
    sleep 0.01
    _sbt_tg_group_wait=$((_sbt_tg_group_wait + 1))
  done
  # Post-wait is absence proof only. No kill -KILL/group retry is safe after ownership is gone.
  if kill -0 "$SBT_TG_PID" 2>/dev/null || kill -0 -- "-$SBT_TG_PID" 2>/dev/null; then
    SBT_TG_STATE=STOPPED_UNSAFE
    return 1
  fi
  SBT_TG_STATE=STOPPED_SAFE
  return 0
}
