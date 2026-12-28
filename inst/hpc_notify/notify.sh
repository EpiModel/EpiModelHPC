#!/bin/bash
## Campaign emails for Slurm runs. See ?swf_notify and README.md in this folder.
##
## A campaign is a named family of slurmworkflow workflows or raw sbatch jobs.
## One small job per campaign watches it from outside and emails when a group
## finishes or a member stops, with what failed and where the rest stands.
##
##   workflows/<wf>/notify/notify.sh start [-s N] [-d DIR]
##   notify.sh add CAMPAIGN --label L --jobs A,B --ok-log F --ok-re RE [...]
##   notify.sh status CAMPAIGN     print the current report, send nothing
##   notify.sh test CAMPAIGN       send a test message from this machine
##
## Run them from the project root, the directory jobs are submitted from. State
## is kept in data/run/.campaigns/<campaign>/. It only reads the queue, logs and
## result files: it never cancels, holds or requeues a job.
##
## It also has to run under bash 3.2 and BSD tools for the package tests, so no
## associative arrays and no GNU-only options.
set -u
export LC_ALL=C

INTERVAL=${NOTIFY_INTERVAL:-300}   # seconds between looks at the queue
CONFIRM=${NOTIFY_CONFIRM:-60}      # a member must be gone from the queue this long
SETTLE=120                         # no report this soon after a registration
COMBINE=3600                       # further stops within this wait for each other
HELD_AFTER=1800                    # jobs held this long are reported
MAX_LOGS=30000                     # do not search more logs than this
MAX_ROWS=15                        # above this, one table row per group
MAX_FAILS=12                       # failed sends before giving up once all has ended
CAMPAIGNS_DIR=data/run/.campaigns
ME=${USER:-$(id -un)}
TAB=$(printf '\t')
NO_LOG="No log was written: the job may have failed to launch."

die() { echo "notify: $*" >&2; exit 1; }
now() { echo "${NOTIFY_NOW:-$(date +%s)}"; }

# --- small helpers ----------------------------------------------------------

# Conf files hold key=value lines. They are read, never sourced.
get() { sed -n "s/^$2=//p" "$1" 2>/dev/null | tail -n 1; }

# put FILE key=value ...: replace the file in one step
put() {
  local file=$1 tmp="$1.tmp.$$" kv
  shift
  for kv in "$@"; do printf '%s\n' "$(printf '%s' "$kv" | tr '\r\n' '  ')"; done > "$tmp" &&
    mv "$tmp" "$file"
}

fmt_date() {  # epoch, format
  date -d "@$1" "+$2" 2>/dev/null || date -r "$1" "+$2"
}
fmt_time() {  # 12/27/26 3:46 am
  fmt_date "$1" '%m/%d/%y %I:%M %p' |
    sed -E 's#(^|/| )0#\1#g; s/AM$/am/; s/PM$/pm/'
}
fmt_span() {  # seconds -> 1 d 3 h, 7 h 28 min, 12 min
  local s=$1
  if [ "$s" -ge 86400 ]; then echo "$((s / 86400)) d $((s % 86400 / 3600)) h"
  elif [ "$s" -ge 3600 ]; then echo "$((s / 3600)) h $((s % 3600 / 60)) min"
  else echo "$((s / 60)) min"; fi
}
safe_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
last_line() { grep -v '^[[:space:]]*$' "$1" 2>/dev/null | tail -n 1; }

# The end of a log, safe to mail: no color codes or control characters, valid
# UTF-8, at most $2 lines of 300 characters
log_tail() {
  tail -n 200 "$1" 2>/dev/null | tr -d '\000-\010\013\014\016-\032' |
    sed "s/$(printf '\033')\[[0-9;]*[A-Za-z]//g" | tr '\r' '\n' |
    grep -v '^[[:space:]]*$' | tail -n "$2" | cut -c1-300 |
    iconv -c -f UTF-8 -t UTF-8 2>/dev/null
}

# "slow urban" in group "slow" is shown as is; "MS" in group "st18e0" is "st18e0 MS"
full_label() {  # group, label
  case "$2" in "$1"*) echo "$2" ;; *) echo "$1 $2" ;; esac
}

plural() { [ "$1" = 1 ] && echo "$1 $2" || echo "$1 $2s"; }

# --- registration -----------------------------------------------------------

# make_campaign NAME: create or update the campaign folder from the C_* values
make_campaign() {
  local d="$PWD/$CAMPAIGNS_DIR/$1" key val old
  mkdir -p "$d/members" "$d/state" "$d/detail" "$d/history" "$d/sent" "$d/mail" ||
    die "cannot create $d"
  CAMPAIGN_DIR=$(cd "$d" && pwd -P)
  old="$CAMPAIGN_DIR/campaign.conf"
  set --
  for key in title mail_to mail_from smtp_host planned daily partition time next_steps dir; do
    eval "val=\${C_$key:-}"
    [ -n "$val" ] || val=$(get "$old" "$key")
    [ "$key" = dir ] && [ -s "$old" ] && val=$(get "$old" dir)
    set -- "$@" "$key=$val"
  done
  put "$old" "$@"
  [ -n "$(get "$old" mail_to)" ] || die "no address: give --mail-to"
  [ -n "$(get "$old" partition)" ] || die "no partition for the notifier job: give --partition"
  if ! cmp -s "$0" "$CAMPAIGN_DIR/notify.sh"; then
    cp "$0" "$CAMPAIGN_DIR/notify.sh.tmp.$$" &&
      chmod +x "$CAMPAIGN_DIR/notify.sh.tmp.$$" &&
      mv "$CAMPAIGN_DIR/notify.sh.tmp.$$" "$CAMPAIGN_DIR/notify.sh"
  fi
}

# Queue a notifier job unless one is already waiting. A second one waits behind
# a running one (singleton) and takes over if that one exits, dies, or reaches
# its time limit. A notifier that finds nothing left to do just exits.
ensure_notifier() {
  local c="$1/campaign.conf" dir name waiting id mail_to
  dir=$(get "$c" dir)
  mail_to=$(get "$c" mail_to)
  name="notify_$(safe_name "$(basename "$dir")")_$(basename "$1")"
  waiting=$(squeue -u "$ME" -h -t PENDING -n "$name" -o %i) || {
    echo "notify: squeue failed, so no notifier job was submitted" >&2
    return 1
  }
  [ -z "$waiting" ] || return 0
  id=$(sbatch --parsable --job-name="$name" --dependency=singleton \
    --partition="$(get "$c" partition)" --time="$(get "$c" time)" \
    --nodes=1 --cpus-per-task=1 --mem=500M --nice=0 --export=NONE \
    --mail-type=FAIL --mail-user="$mail_to" --chdir="$dir" \
    --open-mode=append --output="$1/notifier.log" \
    "$1/notify.sh" run "$1") || {
    echo "notify: the notifier job was not submitted" >&2
    return 1
  }
  echo "notify: notifier job $id ($name) will email $mail_to"
}

cmd_start() {
  local tree conf name first=1 args=() n t
  tree=$(cd "$(dirname "$0")/.." && pwd -P)
  conf="$tree/notify/member.conf"
  [ -f "$conf" ] || die "$conf not found: build the workflow with swf_notify()"
  [ ! -d "$tree/swf.d" ] || die "slurmworkflow 0.2 workflows are not supported yet; use '$tree/swf start'"
  while [ $# -gt 0 ]; do
    case "$1" in
      -s) first=${2:-}; args+=(-s "$first"); shift 2 || die "-s needs a step number" ;;
      -d) cd "${2:-}" || die "cannot enter ${2:-}"; shift 2 ;;
      *) die "unknown option $1 (start takes -s and -d)" ;;
    esac
  done
  case "$first" in '' | *[!0-9]* | 0*) die "-s needs a step number" ;; esac
  n=$(get "$conf" n_steps)
  [ "$first" -le "$n" ] || die "the workflow has $n steps; there is no step $first"
  [ ! -d "$tree/SWF/steps/$((n + 1))" ] || die "steps were added after swf_notify(): call it last and rebuild"
  # Starting twice would run the steps twice and move the logs of the first run
  if squeue -u "$ME" -h -o '%o' | grep -qF "$tree/SWF/"; then
    die "this workflow already has jobs in the queue"
  fi
  name=$(basename "$tree")
  for t in title mail_to mail_from smtp_host planned daily partition time next_steps; do
    eval "C_$t=\$(get \"\$conf\" $t)"
  done
  C_dir=$(pwd -P)
  make_campaign "$(get "$conf" campaign)"
  t="$CAMPAIGN_DIR/members/$(safe_name "$name")"
  touch "$t.stamp"
  "$tree/start_workflow.sh" ${args[@]+"${args[@]}"} || die "start_workflow.sh failed; nothing was registered"
  put "$t.conf" kind=swf "label=$(get "$conf" label)" "group=$(get "$conf" group)" \
    "root=$tree" "dir=$C_dir" "n_steps=$n" "arrays=$(get "$conf" arrays)" \
    "report=$(get "$conf" report)" attach=0 "launched=$(now)"
  ensure_notifier "$CAMPAIGN_DIR"
}

cmd_add() {
  local campaign=${1:-} label='' group='' jobs='' log='' ok_log='' ok_re='' ok_file='' report='' attach=0 t
  [ -n "$campaign" ] || die "usage: notify.sh add CAMPAIGN --label L --jobs A,B --ok-log F --ok-re RE"
  shift
  C_time=7-00:00:00
  while [ $# -gt 0 ]; do
    if [ "$1" = --attach ]; then attach=1; shift; continue; fi
    [ $# -ge 2 ] || die "$1 needs a value"
    case "$1" in
      --label) label=$2 ;;
      --group) group=$2 ;;
      --jobs) jobs=$2 ;;
      --log) log=$2 ;;
      --ok-log) ok_log=$2 ;;
      --ok-re) ok_re=$2 ;;
      --ok-file) ok_file=$2 ;;
      --report) report=$2 ;;
      --title) C_title=$2 ;;
      --mail-to) C_mail_to=$2 ;;
      --mail-from) C_mail_from=$2 ;;
      --smtp-host) C_smtp_host=$2 ;;
      --planned) C_planned=$2 ;;
      --daily) C_daily=$2 ;;
      --partition) C_partition=$2 ;;
      --time) C_time=$2 ;;
      --next) C_next_steps=$2 ;;
      *) die "unknown option $1" ;;
    esac
    shift 2
  done
  [ -n "$label" ] && [ -n "$jobs" ] || die "add needs --label and --jobs"
  if [ -n "$ok_log" ]; then
    [ -n "$ok_re" ] || die "--ok-log needs --ok-re"
    echo | grep -E "$ok_re" > /dev/null 2>&1
    [ $? -le 1 ] || die "--ok-re is not a valid extended regular expression"
  else
    [ -n "$ok_file" ] || die "add needs --ok-log with --ok-re, or --ok-file"
  fi
  group=${group:-$label}
  C_dir=$(pwd -P)
  make_campaign "$(safe_name "$campaign")"
  t="$CAMPAIGN_DIR/members/$(safe_name "$group")__$(safe_name "$label")"
  # Results newer than the stamp belong to this launch
  touch "$t.stamp"
  put "$t.conf" kind=jobs "label=$label" "group=$group" "dir=$C_dir" "jobs=$jobs" \
    "log=$log" "ok_log=$ok_log" "ok_re=$ok_re" "ok_file=$ok_file" \
    "report=$report" "attach=$attach" "launched=$(now)"
  ensure_notifier "$CAMPAIGN_DIR"
}

# --- state of each member ---------------------------------------------------

# One squeue call per look. The listing counts only if squeue worked and, inside
# the notifier job, shows that job: an empty answer must not read as "all ended".
read_queue() {
  squeue -u "$ME" -h -r -o '%i|%T|%j|%r|%Z|%o' > "$WORK/queue" 2> "$WORK/queue.err" || return 1
  [ -z "${SLURM_JOB_ID:-}" ] || grep -q "^$SLURM_JOB_ID|" "$WORK/queue"
}

# The queue lines of a member. A workflow's jobs are known by their script path,
# which sits inside its tree. Raw jobs are known by id, or by exact name in the
# directory they were launched from, so another project's jobs never match.
member_jobs() {
  if [ "$kind" = swf ]; then
    awk -F'|' -v p="$root/SWF/" 'index($6, p) == 1' "$WORK/queue"
  else
    awk -F'|' -v d="$dir" -v jobs=",$jobs," '{
      id = $1; sub(/_.*/, "", id)
      if (index(jobs, "," id ",") || ($5 == d && index(jobs, "," $3 ","))) print
    }' "$WORK/queue"
  fi
}

load_member() {  # path of the .conf file
  local k
  id=$(basename "$1" .conf)
  stamp="${1%.conf}.stamp"
  for k in kind label group root dir jobs n_steps arrays log ok_log ok_re ok_file report attach launched; do
    eval "$k=\$(get \"\$1\" $k)"
  done
}

update_member() {
  local file="$STATE/state/$id" lines n running held t old_state old_launch run
  t=$(now)
  old_state=$(get "$file" state)
  old_launch=$(get "$file" launched)
  if [ -n "$old_state" ] && [ "$old_launch" != "$launched" ]; then
    push_history
    old_state=''
    : > "$file"
  fi
  # Counts the times its jobs came back after it had ended (resubmitted by hand)
  run=$(get "$file" run)
  run=${run:-0}
  lines=$(member_jobs)
  if [ -n "$lines" ]; then
    case "$old_state" in done | stopped) push_history; run=$((run + 1)) ;; esac
    n=$(printf '%s\n' "$lines" | wc -l | tr -d ' ')
    running=$(printf '%s\n' "$lines" | awk -F'|' '$2 != "PENDING"' | wc -l | tr -d ' ')
    # Held: nothing runs, and what waits is held or waits on what is held
    held=$(printf '%s\n' "$lines" | awk -F'|' '
      $4 ~ /[Hh]eld|HoldMax|NeverSatisfied|BadConstraints/ { h++; next }
      $4 == "Dependency" { next }
      { other = 1 }
      END { print (h && !other) ? 1 : 0 }')
    if [ "$held" = 1 ]; then
      held=$(get "$file" held_since)
      held=${held:-$t}
    else
      held=''
    fi
    put "$file" "launched=$launched" "run=$run" state=active "running=$running" "waiting=$((n - running))" \
      "step=$(printf '%s\n' "$lines" | sed -n 's#^.*/SWF/steps/\([0-9]*\)/job\.sh$#\1#p' | sort -n | tail -n 1)" \
      "held_since=$held" "seen=1"
    return
  fi
  case "$old_state" in done | stopped) return ;; esac
  # Gone from the queue: believe it only when a later look agrees
  local gone
  gone=$(get "$file" gone_since)
  if [ -z "$gone" ]; then
    put "$file" "launched=$launched" "run=$run" state=ending "gone_since=$t" "seen=$(get "$file" seen)"
    CONFIRMING=1
  elif [ $((t - gone)) -lt "$CONFIRM" ]; then
    CONFIRMING=1
  else
    settle_member "$gone" "$run"
  fi
}

push_history() {
  local s="$STATE/state/$id" d="$STATE/detail/$id"
  case "$(get "$s" state)" in done | stopped) ;; *) return ;; esac
  printf 'Earlier launch: %s%s, %s. %s\n' "$(get "$s" state)" \
    "$(get "$d.conf" where | sed 's/^./ at &/')" "$(fmt_time "$(get "$s" ended)")" \
    "$(get "$d.conf" tasks)" | sed 's/ *$//' >> "$STATE/history/$id"
}

settle_member() {  # when it left the queue, run
  local state=stopped where='' restart='' logs='' tasks='' seen
  seen=$(get "$STATE/state/$id" seen)
  : > "$WORK/tail"
  if [ "$kind" = swf ]; then settle_swf; else settle_jobs; fi
  put "$STATE/detail/$id.conf" "where=$where" "restart=$restart" "logs=$logs" "tasks=$tasks"
  mv "$WORK/tail" "$STATE/detail/$id.tail"
  : > "$STATE/detail/$id.report"
  if [ -n "$report" ]; then
    (cd "$dir" && limit 20 bash -c "$report") < /dev/null > "$WORK/report" 2>&1
    log_tail "$WORK/report" 20 > "$STATE/detail/$id.report"
  fi
  put "$STATE/state/$id" "launched=$launched" "run=$2" "state=$state" "ended=$1" "seen=$seen"
}

limit() { if command -v timeout > /dev/null 2>&1; then timeout "$@"; else shift; "$@"; fi; }

# slurmworkflow 0.1: each step submits the next controller only if it succeeds,
# and the last controller writes "All steps are done". A chain that ends any
# other way has stopped.
settle_swf() {
  local wf ctrl last step spec
  wf=$(basename "$root")
  ctrl="$root/log/${wf}_controller.out"
  logs="$root/log/"
  if [ ! "$ctrl" -nt "$stamp" ]; then
    where="the start"
    tasks="Its first controller never ran."
    return
  fi
  last=$(last_line "$ctrl")
  step=$(sed -n 's/^Step number \([0-9]*\) has been submitted.*/\1/p' "$ctrl" | tail -n 1)
  case "$last" in
    "All steps are done"*) state='done' ;;
    "Step number "*)
      where="step $step of $n_steps"
      restart=$step
      step_logs "$step"
      if [ -s "$WORK/logs" ]; then log_tail "$(last_task_log)" 15 > "$WORK/tail"
      else echo "$NO_LOG" > "$WORK/tail"; fi
      ;;
    *)
      where="the hand-off after step ${step:-0}"
      log_tail "$ctrl" 10 > "$WORK/tail"
      ;;
  esac
  for spec in $(printf '%s' "$arrays" | tr ',' ' '); do
    step_logs "${spec%%:*}"
    [ -s "$WORK/logs" ] || continue
    count_tasks "${spec#*:}" > "$WORK/count"
    tasks="$tasks${tasks:+ }$(cat "$WORK/count")"
  done
}

# Logs of one step, from this launch only
step_logs() {
  find "$root/log" -maxdepth 1 -name "$(basename "$root")_step$1_*.out" -newer "$stamp" > "$WORK/logs" 2> /dev/null
}

# The task that should have continued the chain: the highest task of the last job
last_task_log() {
  awk -F_ '{ t = $NF; sub(/\.out$/, "", t); print $(NF - 1), t, $0 }' "$WORK/logs" |
    sort -k1,1n -k2,2n | tail -n 1 | cut -d' ' -f3-
}

search_logs() { tr '\n' '\0' < "$WORK/logs" | xargs -0 grep "$@" /dev/null; }

# One sentence on an array step. slurmworkflow's R steps end their log with
# "Workflow ran for:", and slurmstepd writes why it killed a job. A log with
# both finished its work and was killed on the way out.
count_tasks() {  # planned tasks
  local n
  n=$(wc -l < "$WORK/logs" | tr -d ' ')
  if [ "$n" -gt "$MAX_LOGS" ]; then
    echo "$1 tasks; $n logs were too many to search."
    return
  fi
  search_logs -l '^Workflow ran for:' | sort > "$WORK/finished"
  search_logs -l '^Execution halted' | sort > "$WORK/halted"
  search_logs -H 'slurmstepd: error: \*\*\* .* CANCELLED AT' > "$WORK/kills"
  awk -v planned="$1" -v fin="$WORK/finished" -v halt="$WORK/halted" '
    function list(cause,   s, k, a, m) {
      m = 0; s = ""
      for (k in at) { split(k, a, SUBSEP); if (a[1] == cause) { m++; s = s (s == "" ? "" : ", ") a[2] " (" at[k] ")" } }
      if (m == 1) sub(/ \([0-9]+\)$/, "", s)
      return (m == 1 ? "all on " : "on ") s
    }
    BEGIN {
      while ((getline f < fin) > 0) { finished[f] = 1; nf++ }
      while ((getline f < halt) > 0) if (!(f in finished)) { halted[f] = 1; nh++ }
    }
    {
      i = index($0, ".out:"); f = substr($0, 1, i + 3); l = substr($0, i + 5)
      node = l; sub(/^.* ON /, "", node); sub(/ .*$/, "", node)
      cause = "canceled"
      if (l ~ / DUE TO /) { cause = l; sub(/^.* DUE TO /, "", cause); sub(/[ ,]*\*\*\*.*$/, "", cause); sub(/,.*$/, "", cause); cause = tolower(cause) }
      if (f in finished) { if (!(f in late)) { late[f] = 1; nl++ } }
      else { if (!(f in kc)) nk++; kc[f] = cause; kn[f] = node }
    }
    END {
      for (f in kc) { by[kc[f]]++; at[kc[f], kn[f]]++; if (f in halted) { delete halted[f]; nh-- } }
      # A step run several times (a calibration loop) has more logs than tasks
      if (nf) out = nf (nf > planned ? "" : " of " planned) " tasks finished"
      for (c in by) out = out (out == "" ? "" : "; ") by[c] " killed (" c "), " list(c)
      if (nh > 0) out = out (out == "" ? "" : "; ") nh " ended in an R error"
      if (nf && planned - nf - nk - nh > 0) out = out "; " (planned - nf - nk - nh) " others did not finish or never ran"
      if (nl) out = out "; " nl " killed after finishing, nothing lost"
      if (out != "") print out "."
    }' "$WORK/kills"
}

settle_jobs() {
  local f
  logs=$log
  if [ -n "$ok_log" ]; then
    logs="$log${log:+ }$ok_log"
    # Only the last line counts: logs append, so a failed retry sits below an
    # earlier success
    if [ "$attach" = 1 ] || [ "$dir_ok_log" -nt "$stamp" ]; then
      last_line "$dir_ok_log" | grep -qE "$ok_re" && state='done'
    fi
  elif [ -e "$dir_ok_file" ] && { [ "$attach" = 1 ] || [ "$dir_ok_file" -nt "$stamp" ]; }; then
    state='done'
  fi
  [ "$state" = stopped ] || return
  if [ -n "$ok_log" ]; then tasks="$(basename "$ok_log") does not end in its success line."
  else tasks="$ok_file was not written."; fi
  for f in "$dir_log" "$dir_ok_log"; do
    [ -f "$f" ] || continue
    echo "$(basename "$f"):" >> "$WORK/tail"
    log_tail "$f" 8 | sed 's/^/  /' >> "$WORK/tail"
  done
  [ -s "$WORK/tail" ] || echo "$NO_LOG" > "$WORK/tail"
}
abs() { case "$1" in '' | /*) echo "$1" ;; *) echo "$dir/$1" ;; esac; }

update_all() {
  local conf
  CONFIRMING=0
  for conf in "$CAMPAIGN_DIR"/members/*.conf; do
    [ -f "$conf" ] || continue
    load_member "$conf"
    if [ "$kind" = jobs ]; then
      dir_log=$(abs "$log"); dir_ok_log=$(abs "$ok_log"); dir_ok_file=$(abs "$ok_file")
    fi
    update_member
  done
}

# --- report -----------------------------------------------------------------

# rows: launched.run, group, label, id, state, text (tab separated), in launch order.
# Workflow trees of this campaign that were copied here but not started are
# listed too, so a group is not called finished before all of it was launched.
make_rows() {
  local conf s d text t c
  t=$(now)
  for conf in "$CAMPAIGN_DIR"/members/*.conf; do
    [ -f "$conf" ] || continue
    load_member "$conf"
    s="$STATE/state/$id"; d="$STATE/detail/$id"
    local state n
    state=$(get "$s" state)
    text=''
    case "$state" in
      done | stopped)
        text=$(get "$d.conf" tasks)
        n=$(get "$d.conf" where)
        [ -z "$n" ] || text="At $n. $text"
        if [ "$(get "$s" seen)" = 1 ] || [ "$attach" = 0 ]; then
          n=$(get "$s" ended)
          text="$text Ended $(fmt_time "$n")"
          [ "$attach" = 1 ] || text="$text, after $(fmt_span $((n - launched)))"
          text="$text."
        fi
        ;;
      active)
        n=$(get "$s" step)
        [ -z "$n" ] || text="step $n of $n_steps: "
        text="$text$(get "$s" running) running, $(get "$s" waiting) waiting"
        [ -z "$(get "$s" held_since)" ] || text="$text (held)"
        [ "$(get "$s" running)" != 0 ] || state=waiting
        ;;
      ending) text="left the queue, being checked" ;;
      *) state=active; text="just registered" ;;
    esac
    n=$(get "$s" run)
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$launched.${n:-0}" "$group" "$label" "$id" "$state" "$(echo "$text" | sed 's/^ *//')"
  done | sort -t "$TAB" -k1,1n -s
  for conf in "$(get "$CAMPAIGN_DIR/campaign.conf" dir)"/workflows/*/notify/member.conf; do
    [ -f "$conf" ] || continue
    [ "$(get "$conf" campaign)" = "$(basename "$CAMPAIGN_DIR")" ] || continue
    c=$(safe_name "$(basename "$(dirname "$(dirname "$conf")")")")
    [ ! -f "$CAMPAIGN_DIR/members/$c.conf" ] || continue
    printf '9999999999\t%s\t%s\t%s\tunlaunched\tnot launched\n' "$(get "$conf" group)" "$(get "$conf" label)" "$c"
  done
}

count_state() { awk -F'\t' -v s="$1" '$5 ~ "^(" s ")$"' "$WORK/rows" | wc -l | tr -d ' '; }

esc() { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'; }

color() {
  case "$1" in
    done) echo '#e3f1e5' ;; stopped) echo '#f8d9d6' ;;
    active | ending) echo '#dfeaf6' ;; *) echo '#eeeeee' ;;
  esac
}
word() {
  case "$1" in
    stopped) echo STOPPED ;; active | ending) echo running ;; waiting) echo waiting ;;
    unlaunched) echo 'not launched' ;; *) echo "$1" ;;
  esac
}

# Text and HTML are written side by side: compose HEADLINE writes body.txt and
# body.html. Tables become short lines in the text part, since mail programs
# show it in a proportional font. The table covers the whole campaign; details
# are given for the members listed in $WORK/fresh, and for every stopped one
# once nothing is left running.
compose() {
  local c="$CAMPAIGN_DIR/campaign.conf" T="$WORK/body.txt" H="$WORK/body.html"
  local title dir_ group label id state text n first g names s l total
  local TD='style="padding:4px 10px;border:1px solid #cccccc;vertical-align:top"'
  local PRE='style="background:#f5f5f5;padding:8px;font-family:Menlo,Consolas,monospace;font-size:12px;white-space:pre-wrap"'
  title=$(get "$c" title)
  dir_=$(get "$c" dir)
  total=$TOTAL
  {
    echo "$1"
    echo
    echo "$title. $(fmt_time "$(now)")"
    echo "$N_DONE of $total done, $N_ACTIVE running, $N_WAITING waiting, $N_STOPPED stopped$([ "$N_UNLAUNCHED" = 0 ] || echo ", $N_UNLAUNCHED not launched")"
    echo
  } > "$T"
  {
    echo '<html><body style="font-family:Arial,sans-serif;font-size:14px;color:#222222">'
    echo "<p style=\"font-size:16px\"><b>$(echo "$1" | esc)</b></p>"
    echo "<p>$(echo "$title. $(fmt_time "$(now)")" | esc)<br>"
    echo "$N_DONE of $total done, $N_ACTIVE running, $N_WAITING waiting, $N_STOPPED stopped$([ "$N_UNLAUNCHED" = 0 ] || echo ", $N_UNLAUNCHED not launched")</p>"
    echo '<table style="border-collapse:collapse;font-size:13px">'
  } > "$H"

  if [ "$(wc -l < "$WORK/rows")" -le "$MAX_ROWS" ]; then
    echo "<tr><th $TD>Run</th><th $TD>State</th><th $TD>Detail</th></tr>" >> "$H"
    while IFS="$TAB" read -r _ group label id state text; do
      l=$(full_label "$group" "$label")
      [ "$state" != unlaunched ] || text=''
      echo "- $l: $(word "$state")${text:+. $text}" >> "$T"
      echo "<tr><td $TD>$(echo "$l" | esc)</td><td $TD bgcolor=\"$(color "$state")\">$(word "$state")</td><td $TD>$(echo "$text" | esc)</td></tr>" >> "$H"
    done < "$WORK/rows"
  else
    echo "<tr><th $TD>Group</th><th $TD>Done</th><th $TD>Running</th><th $TD>Waiting</th><th $TD>Stopped</th></tr>" >> "$H"
    awk -F'\t' '!seen[$2]++ { print $2 }' "$WORK/rows" > "$WORK/groups"
    while IFS= read -r g; do
      echo "<tr><td $TD>$(echo "$g" | esc)</td>" >> "$H"
      l="- $g:"
      for s in 'done' 'active|ending' 'waiting|unlaunched' 'stopped'; do
        names=$(awk -F'\t' -v g="$g" -v s="$s" '$2 == g && $5 ~ "^(" s ")$" { printf "%s%s", (n++ ? ", " : ""), $3 }' "$WORK/rows")
        n=$(awk -F'\t' -v g="$g" -v s="$s" '$2 == g && $5 ~ "^(" s ")$"' "$WORK/rows" | wc -l | tr -d ' ')
        first=${s%%|*}
        echo "<td $TD$([ "$n" = 0 ] || echo " bgcolor=\"$(color "$first")\"")>$([ "$n" = 0 ] && echo 0 || echo "$n: $(echo "$names" | esc)")</td>" >> "$H"
        [ "$n" = 0 ] || l="$l $n $(word "$first") ($names);"
      done
      echo '</tr>' >> "$H"
      echo "${l%;}" >> "$T"
    done < "$WORK/groups"
  fi
  echo '</table>' >> "$H"

  # What stopped, and why
  while IFS="$TAB" read -r _ group label id state text; do
    [ "$state" = stopped ] || continue
    [ $((N_ACTIVE + N_WAITING)) = 0 ] || grep -qxF "$id" "$WORK/fresh" || continue
    local d="$STATE/detail/$id" conf="$CAMPAIGN_DIR/members/$id.conf" r root_
    l=$(full_label "$group" "$label")
    case "$text" in At\ *) text="STOPPED: $l at ${text#At }" ;; *) text="STOPPED: $l. $text" ;; esac
    printf '\n%s\n' "$text" >> "$T"
    echo "<p style=\"margin-top:18px\"><b>$(echo "$text" | esc)</b></p>" >> "$H"
    if [ -s "$d.tail" ]; then
      echo "Last lines of its log:" >> "$T"
      sed 's/^/    /' "$d.tail" >> "$T"
      { echo "<p>Last lines of its log:</p><pre $PRE>"; esc < "$d.tail"; echo '</pre>'; } >> "$H"
    fi
    r=$(get "$d.conf" logs | sed "s#$dir_/##g")
    [ -z "$r" ] || { echo "Logs: $r" >> "$T"; echo "<p>Logs: $(echo "$r" | esc)</p>" >> "$H"; }
    r=$(get "$d.conf" restart)
    if [ -n "$r" ]; then
      root_=$(get "$conf" root | sed "s#^$dir_/##")
      r="After fixing the cause, restart from that step: ./$root_/notify/notify.sh start -s $r"
      echo "$r" >> "$T"; echo "<p>$(echo "$r" | esc)</p>" >> "$H"
    fi
  done < "$WORK/rows"

  # Earlier launches and project lines, on one line when there is only one
  while IFS="$TAB" read -r _ group label id state text; do
    grep -qxF "$id" "$WORK/fresh" || continue
    { cat "$STATE/history/$id"; case "$state" in done | stopped) cat "$STATE/detail/$id.report" ;; esac; } \
      2> /dev/null | tail -n 25 > "$WORK/lines"
    [ -s "$WORK/lines" ] || continue
    l=$(full_label "$group" "$label")
    if [ "$(wc -l < "$WORK/lines")" -le 1 ]; then
      printf '\n%s: %s\n' "$l" "$(cat "$WORK/lines")" >> "$T"
      echo "<p style=\"margin:6px 0\"><b>$(echo "$l" | esc):</b> $(esc < "$WORK/lines")</p>" >> "$H"
    else
      { printf '\n%s:\n' "$l"; sed 's/^/    /' "$WORK/lines"; } >> "$T"
      { echo "<p style=\"margin-bottom:2px\"><b>$(echo "$l" | esc)</b></p><pre $PRE>"; esc < "$WORK/lines"; echo '</pre>'; } >> "$H"
    fi
  done < "$WORK/rows"

  r=$(get "$c" next_steps)
  if [ -n "$r" ] && [ $((N_ACTIVE + N_WAITING)) = 0 ]; then
    printf '\nNext: %s\n' "$r" >> "$T"
    echo "<p><b>Next:</b> $(echo "$r" | esc)</p>" >> "$H"
  fi
  r="Same report any time, from $dir_: ./$CAMPAIGNS_DIR/$(basename "$CAMPAIGN_DIR")/notify.sh status $(basename "$CAMPAIGN_DIR")"
  printf '\n%s\n' "$r" >> "$T"
  { echo "<p style=\"color:#666666;font-size:12px\">$(echo "$r" | esc)</p>"; echo '</body></html>'; } >> "$H"
}

count_all() {
  make_rows > "$WORK/rows"
  N_DONE=$(count_state 'done')
  N_STOPPED=$(count_state stopped)
  N_ACTIVE=$(count_state 'active|ending')
  N_WAITING=$(count_state waiting)
  N_UNLAUNCHED=$(count_state unlaunched)
  TOTAL=$(wc -l < "$WORK/rows" | tr -d ' ')
  local planned
  planned=$(get "$CAMPAIGN_DIR/campaign.conf" planned)
  case "$planned" in '' | *[!0-9]*) ;; *)
    if [ "$planned" -gt "$TOTAL" ]; then
      N_UNLAUNCHED=$((N_UNLAUNCHED + planned - TOTAL)); TOTAL=$planned
    fi ;;
  esac
}

# --- mail -------------------------------------------------------------------

# Compute nodes run no mail service, so a message goes straight to the mail
# server of the recipient's domain. The default is where Microsoft 365 receives
# mail for a domain (emory.edu: emory-edu.mail.protection.outlook.com).
send_mail() {  # subject; body.txt and body.html are in $WORK
  local c="$CAMPAIGN_DIR/campaign.conf" to from host domain n f first b mid
  to=$(get "$c" mail_to)
  domain=${to##*@}
  host=$(get "$c" smtp_host)
  host=${host:-$(echo "$domain" | tr . -).mail.protection.outlook.com}
  from=$(get "$c" mail_from)
  if [ -z "$from" ]; then
    b=$(dnsdomainname 2>/dev/null)
    case "$b" in *.*) ;; *) b=$domain ;; esac
    from="$ME@$b"
  fi
  n=$(ls "$CAMPAIGN_DIR/mail" | sed -n 's/^\([0-9]*\)\.eml$/\1/p' | sort -n | tail -n 1)
  n=$(printf '%04d' $((10#${n:-0} + 1)))
  f="$CAMPAIGN_DIR/mail/$n"
  first=$(cat "$CAMPAIGN_DIR/sent/first_id" 2>/dev/null)
  mid="<swfnotify.$(basename "$CAMPAIGN_DIR").$(now).$n@${from##*@}>"
  b="swfnotify-$(now)-$n"
  cp "$WORK/body.txt" "$f.txt"
  cp "$WORK/body.html" "$f.html"
  {
    echo "From: Slurm campaigns <$from>"
    echo "To: $to"
    echo "Subject: $(printf '%s' "$1" | tr -c '\40-\176' '?')"
    echo "Date: $(fmt_date "$(now)" '%a, %d %b %Y %H:%M:%S %z')"
    echo "Message-ID: $mid"
    [ -z "$first" ] || { echo "In-Reply-To: $first"; echo "References: $first"; }
    echo "MIME-Version: 1.0"
    echo "Content-Type: multipart/alternative; boundary=\"$b\""
    echo
    for part in txt html; do
      echo "--$b"
      echo "Content-Type: text/$([ "$part" = txt ] && echo plain || echo html); charset=utf-8"
      echo "Content-Transfer-Encoding: base64"
      echo
      base64 < "$WORK/body.$part" | tr -d '\n' | fold -w 76
      echo
    done
    echo "--$b--"
  } | awk '{ printf "%s\r\n", $0 }' > "$f.eml"
  if curl -sS --connect-timeout 30 --max-time 120 --ssl-reqd \
    "smtp://$host:25/$(hostname)" --mail-from "$from" --mail-rcpt "$to" \
    --upload-file "$f.eml"; then
    [ -n "$first" ] || echo "$mid" > "$CAMPAIGN_DIR/sent/first_id"
    rm -f "$CAMPAIGN_DIR/sent/failures"
    echo "[notify] $(fmt_time "$(now)") sent $n: $1"
  else
    echo x >> "$CAMPAIGN_DIR/sent/failures"
    mv "$f.eml" "$f.unsent"
    echo "[notify] $(fmt_time "$(now)") NOT SENT $n: $1"
    return 1
  fi
}

# --- what to send -----------------------------------------------------------

# Did all of a group end well before it was registered with --attach? That is
# not news, so it shows in the table but is not announced.
finished_before() {  # group
  local id
  for id in $(awk -F'\t' -v g="$1" '$2 == g { print $4 }' "$WORK/rows"); do
    [ "$(get "$CAMPAIGN_DIR/members/$id.conf" attach)" = 1 ] &&
      [ "$(get "$STATE/state/$id" seen)" != 1 ] &&
      [ "$(get "$STATE/state/$id" state)" = 'done' ] || return 1
  done
}

# Each event is a marker file in sent/ with the launch it was sent for. Events
# found in one look go out in one email, and are marked only once it is accepted.
# Returns: 0 something is still active, 10 look again soon, 20 nothing left.
tick() {
  local t newest conf id launched state group label active at_rest=0
  local stops='' n_stops=0 finished='' n_finished=0 held='' urgent=0 daily hour today last line='' subject n_group
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/notify.XXXXXX") || return 10
  trap 'rm -rf "$WORK"' EXIT
  t=$(now)
  if ! read_queue; then
    echo "[notify] $(fmt_time "$t") squeue gave no usable answer; nothing decided"
    rm -rf "$WORK"
    return 10
  fi
  update_all
  count_all
  active=$((N_ACTIVE + N_WAITING))
  : > "$WORK/marks"
  : > "$WORK/fresh"

  newest=$(cat "$CAMPAIGN_DIR"/members/*.conf 2>/dev/null | sed -n 's/^launched=//p' | sort -n | tail -n 1)
  if [ $((t - ${newest:-0})) -lt "$SETTLE" ]; then
    rm -rf "$WORK"
    return 10
  fi

  # Members that stopped or are held since they were last mentioned
  while IFS="$TAB" read -r launched group label id state _; do
    if [ "$state" = stopped ] && [ "$(cat "$CAMPAIGN_DIR/sent/stop_$id" 2>/dev/null)" != "$launched" ]; then
      n_stops=$((n_stops + 1))
      stops="$stops${stops:+, }$(full_label "$group" "$label")"
      [ "$n_stops" != 1 ] || line=$(get "$STATE/detail/$id.conf" where | sed 's/^./ at &/')
      printf 'stop_%s\t%s\n' "$id" "$launched" >> "$WORK/marks"
      echo "$id" >> "$WORK/fresh"
    fi
    last=$(get "$STATE/state/$id" held_since)
    if [ -n "$last" ] && [ $((t - last)) -ge "$HELD_AFTER" ] &&
      [ "$(cat "$CAMPAIGN_DIR/sent/held_$id" 2>/dev/null)" != "$launched" ]; then
      held="$held${held:+, }$(full_label "$group" "$label")"
      printf 'held_%s\t%s\n' "$id" "$launched" >> "$WORK/marks"
      urgent=1
    fi
  done < "$WORK/rows"

  # Groups with nothing left to run, whose endings are new
  awk -F'\t' '
    !seen[$2]++ { order[++n] = $2 }
    $5 != "done" && $5 != "stopped" { open[$2] = 1 }
    $5 == "done" { ok[$2]++ }
    { size[$2]++; sig[$2] = sig[$2] $4 ":" $1 ":" $5 " " }
    END { for (i = 1; i <= n; i++) { g = order[i]; if (!(g in open)) print g "\t" ok[g] + 0 "\t" size[g] "\t" sig[g] } }
  ' "$WORK/rows" > "$WORK/closed"
  while IFS="$TAB" read -r group last n_group line_sig; do
    id="group_$(safe_name "$group")"
    [ "$(cat "$CAMPAIGN_DIR/sent/$id" 2>/dev/null)" != "$line_sig" ] || continue
    if finished_before "$group"; then echo "$line_sig" > "$CAMPAIGN_DIR/sent/$id"; continue; fi
    printf '%s\t%s\n' "$id" "$line_sig" >> "$WORK/marks"
    awk -F'\t' -v g="$group" '$2 == g { print $4 }' "$WORK/rows" >> "$WORK/fresh"
    # A group where everything stopped is already covered by the stops
    [ "$last" != 0 ] || continue
    finished="$finished${finished:+, }$group"
    [ "$last" = "$n_group" ] || finished="$finished ($last of $n_group done)"
    n_finished=$((n_finished + 1))
    urgent=1
  done < "$WORK/closed"

  # Stops go out at once, then at most once per COMBINE seconds
  last=$(cat "$CAMPAIGN_DIR/sent/last_stop" 2>/dev/null)
  if [ "$n_stops" -gt 0 ] && [ $((t - ${last:-0})) -ge "$COMBINE" ]; then urgent=1; fi
  if [ "$active" = 0 ]; then
    at_rest=1
    [ ! -s "$WORK/marks" ] || urgent=1
  fi

  daily=$(get "$CAMPAIGN_DIR/campaign.conf" daily)
  today=$(fmt_date "$t" %Y%m%d)
  hour=$(fmt_date "$t" %H)
  if [ -n "$daily" ] && [ "$at_rest" = 0 ]; then
    last=$(cat "$CAMPAIGN_DIR/sent/daily" 2>/dev/null)
    # Registered after today's hour: the first one is tomorrow
    if [ -z "$last" ] && [ "$((10#$hour))" -ge "$daily" ]; then
      last=$today
      echo "$today" > "$CAMPAIGN_DIR/sent/daily"
    fi
    if [ "$last" != "$today" ] && [ "$((10#$hour))" -ge "$daily" ]; then
      printf 'daily\t%s\n' "$today" >> "$WORK/marks"
      urgent=1
    fi
  fi

  # Something else is just ending: wait the minute it takes to include it
  [ "$CONFIRMING" = 0 ] || urgent=0

  if [ "$urgent" = 1 ]; then
    if [ "$n_stops" = 1 ]; then subject="STOPPED: $stops$line"
    elif [ "$n_stops" -gt 3 ]; then subject="STOPPED: $n_stops runs"
    elif [ "$n_stops" -gt 0 ]; then subject="STOPPED: $stops"
    else subject=''; fi
    [ "$n_finished" -le 4 ] || finished="$n_finished groups"
    [ -z "$finished" ] || subject="$subject${subject:+; }Finished: $finished"
    [ -z "$held" ] || subject="$subject${subject:+; }HELD in the queue: $held"
    if [ "$at_rest" = 1 ]; then
      if [ "$N_DONE" = "$TOTAL" ]; then subject="$subject; all $TOTAL done"
      else subject="$subject; nothing left running ($N_DONE of $TOTAL done)"; fi
    elif [ -n "$subject" ]; then subject="$subject; $N_DONE of $TOTAL done, $active to go"
    else subject="Status: $N_DONE of $TOTAL done, $active running or waiting, $N_STOPPED stopped"; fi
    compose "$subject"
    if send_mail "[$(basename "$CAMPAIGN_DIR")] $subject"; then
      while IFS="$TAB" read -r id line; do
        printf '%s\n' "$line" > "$CAMPAIGN_DIR/sent/$id"
      done < "$WORK/marks"
      [ "$n_stops" = 0 ] || echo "$t" > "$CAMPAIGN_DIR/sent/last_stop"
      # A day's status is covered by any email sent after its hour
      if [ -n "$daily" ] && [ "$((10#$hour))" -ge "$daily" ]; then echo "$today" > "$CAMPAIGN_DIR/sent/daily"; fi
    else
      at_rest=0
      [ "$active" -gt 0 ] || [ "$(wc -l < "$CAMPAIGN_DIR/sent/failures")" -lt "$MAX_FAILS" ] || at_rest=2
    fi
  fi
  rm -rf "$WORK"
  [ "$at_rest" != 2 ] || return 30
  [ "$at_rest" != 1 ] || return 20
  [ "$CONFIRMING" = 0 ] || return 10
  return 0
}

cmd_run() {
  local rc left
  echo "[notify] start $(date) on $(hostname), job ${SLURM_JOB_ID:-none}"
  while :; do
    # Under an hour of its time limit left (mm:ss): hand over to the next job now,
    # since reaching the limit would read as a failure
    left=$([ -z "${SLURM_JOB_ID:-}" ] || squeue -h -j "$SLURM_JOB_ID" -o %L 2>/dev/null)
    case "$left" in
      '' | *-* | *:*:* | [!0-9]*) ;;
      *) ensure_notifier "$CAMPAIGN_DIR" && { echo "[notify] $(date) handing over"; return 0; } ;;
    esac
    # In a subshell, so that one bad look cannot end the watch
    (tick)
    rc=$?
    case $rc in
      20) echo "[notify] $(date) nothing left to watch; exiting"; return 0 ;;
      30) echo "[notify] $(date) email could not be sent; giving up"; return 1 ;;
      0) ensure_notifier "$CAMPAIGN_DIR" || true; sleep "$INTERVAL" ;;
      *) sleep "$CONFIRM" ;;
    esac
  done
}

cmd_status() {
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/notify.XXXXXX") || die "no temporary directory"
  trap 'rm -rf "$WORK"' EXIT
  STATE="$WORK/copy"
  mkdir "$STATE"
  cp -R "$CAMPAIGN_DIR/state" "$CAMPAIGN_DIR/detail" "$CAMPAIGN_DIR/history" "$STATE/"
  # Logs are searched by the notifier job only, never from a login node
  CONFIRM=99999999999
  read_queue || die "squeue failed"
  update_all
  count_all
  cut -f4 "$WORK/rows" > "$WORK/fresh"
  compose "$(basename "$CAMPAIGN_DIR"): current state"
  cat "$WORK/body.txt"
}

cmd_test() {
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/notify.XXXXXX") || die "no temporary directory"
  trap 'rm -rf "$WORK"' EXIT
  count_all
  : > "$WORK/fresh"
  compose "Test message from $(hostname)"
  send_mail "[$(basename "$CAMPAIGN_DIR")] Test message from $(hostname)"
}

# --- commands ---------------------------------------------------------------

use_campaign() {
  case "${1:-}" in
    '') die "which campaign?" ;;
    /*) CAMPAIGN_DIR=$1 ;;
    *) CAMPAIGN_DIR="$PWD/$CAMPAIGNS_DIR/$1" ;;
  esac
  [ -f "$CAMPAIGN_DIR/campaign.conf" ] || die "no campaign at $CAMPAIGN_DIR"
  STATE=$CAMPAIGN_DIR
}

cmd=${1:-}
[ $# -eq 0 ] || shift
case "$cmd" in
  start) cmd_start "$@" ;;
  add) cmd_add "$@" ;;
  status) use_campaign "${1:-}"; cmd_status ;;
  test) use_campaign "${1:-}"; cmd_test ;;
  run) use_campaign "${1:-}"; cmd_run ;;
  tick) use_campaign "${1:-}"; tick ;;  # one look, for the tests
  *) sed -n '2,/^## It also/p' "$0" | sed '$d; s/^## \{0,1\}//'; [ -z "$cmd" ] || [ "$cmd" = help ] || exit 2 ;;
esac
