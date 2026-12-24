#!/bin/sh
# 冲突雷达：同一个仓库或目录里同时干活的 agent 要标出来，别的不标。
. "$(dirname "$0")/lib.sh"
start_server

# 一个仓库（两个子目录）、它的一个 worktree、一个不是仓库的目录、一个只有一个 agent 的目录
REPO="$TMP/repo" TREE="$TMP/tree" PLAIN="$TMP/plain" ALONE="$TMP/alone"
mkdir -p "$REPO/api" "$REPO/web" "$PLAIN" "$ALONE"
git -C "$REPO" init -q
git -C "$REPO" -c user.name=Test -c user.email=test@example.com commit -q --allow-empty -m init
git -C "$REPO" worktree add -q "$TREE"
REAL=$(cd "$REPO" && pwd -P) # server 看到的是解开软链后的路径（/tmp -> /private/tmp）

# worker 名字 状态记录 目录：和 lib.sh 的 agent 一样，只是让假 agent 自成一个前台作业（set -m）。
# 直接起的命令和 login 同一个进程组，Rex 报的前台进程就是 root 的 login，读不到目录；
# 真的 agent 是从交互 shell 或登录 shell 里起的，本来就是前台作业
worker() {
  b=$(new_tab "{\"flavor\":\"com.superlogical.terminal.shell\",\"options\":{\"shell\":\"none\",\"cwd\":\"$3\",\"command\":[\"/bin/sh\",\"-c\",\"set -m; /bin/sh \\\"\$0\\\" \\\"\$@\\\"\",\"$TMP/agent.sh\",\"$TMP\",\"$1\",\"$2\"]}}")
  rex block call -s "$SID" -b "$b" resize '{"columns":80,"rows":24}' >/dev/null
  echo "$b"
}

API=$(worker api "state=working:app=demo" "$REPO/api")
WEB=$(worker web "state=working:app=demo" "$REPO/web")
WT=$(worker tree "state=working:app=demo" "$TREE")
ONE=$(worker one "state=working:app=demo" "$PLAIN")
TWO=$(worker two "state=blocked:kind=question:app=demo" "$PLAIN")
SOLO=$(worker solo "state=working:app=demo" "$ALONE")
open_bar 120 30
wait_for "the bar never listed all six agents" shows "1 needs you · 5 working"

groups() { call conflicts | jq -r "$1"; }
# 一组里有哪些 agent，排好序用空格连起来，方便比较
members() { groups ".groups[] | select(.place == \"$1\") | .agents | sort | join(\" \")"; }
sorted() { printf '%s\n' "$@" | sort | tr '\n' ' ' | sed 's/ $//'; }
flagged() { [ "$(groups '.groups | length')" = "$1" ]; }

# 目录要等全量扫描才读，根目录在扫描时查
call rescan >/dev/null
wait_for "the two shared places were not found" flagged 2
[ "$(members "$REAL")" = "$(sorted "$API" "$WEB")" ] || fail "the repository should hold the two agents in its subdirectories, got: $(call conflicts)"
[ "$(members "$(cd "$PLAIN" && pwd -P)")" = "$(sorted "$ONE" "$TWO")" ] || fail "the plain directory should hold its two agents, got: $(call conflicts)"
groups '.groups[].agents[]' | grep -q -x "$WT" && fail "a worktree is a different place from its repository"
groups '.groups[].agents[]' | grep -q -x "$SOLO" && fail "an agent alone in its directory is not a conflict"
shows "⚠ 4 share a directory" || fail "the header should count the four agents in conflicts"
[ "$(screen | grep -c '⚠')" -ge 2 ] || fail "the cats in a conflict should carry a ⚠ badge"

# 选中一个，最后一行说它和谁撞了、在哪
call go "{\"id\":\"$API\"}" >/dev/null
wait_for "the last line should say where and with whom" shows "/repo with demo"
shows "shares " || fail "the last line should start the conflict with 'shares'"

# 一个闲下来，冲突马上解除：靠状态事件，不用再扫描
to_agent "$WEB" "status:state=idle:app=demo"
wait_for "the conflict did not clear when one agent went idle" flagged 1
wait_for "the header should drop to two agents" shows "⚠ 2 share a directory"
[ -z "$(members "$REAL")" ] || fail "the repository should no longer be a conflict"
to_agent "$WEB" "status:state=working:app=demo"
wait_for "the conflict did not come back when the agent resumed" flagged 2

# w 在同一处的几个之间转。排序：等你回答的 two 第一，one 是第五个
call go "{\"id\":\"$ONE\"}" >/dev/null
wait_for "go did not select the agent" shows "5/6"
key w
wait_for "w did not move to the other agent in the directory" shows "1/6"
key w
wait_for "w did not move back" shows "5/6"
call go "{\"id\":\"$SOLO\"}" >/dev/null
[ "$(call rival | jq -r .ok)" = false ] || fail "rival should fail for an agent with no conflict"
wait_for "it should say there is no other agent" shows "No other agent is working in this directory"

# 家目录不是仓库根时，两个 agent 都在那儿不算冲突（家目录本身是仓库的机器上跳过）
if ! git -C "$HOME" rev-parse --show-toplevel >/dev/null 2>&1; then
  H1=$(worker home1 "state=working:app=demo" "$HOME")
  H2=$(worker home2 "state=working:app=demo" "$HOME")
  wait_for "the bar never listed the two agents in the home directory" shows "7 working"
  call rescan >/dev/null
  cwd_known() { [ "$(pets ".pets[] | select(.id == \"$H2\") | .cwd")" = "$HOME" ]; }
  wait_for "the home directory agents' directory was never read" cwd_known
  sleep 1
  flagged 2 || fail "the home directory should not count as a shared place, got: $(call conflicts)"
fi
screen
pass
