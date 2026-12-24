#!/bin/sh
# 跑 tests/ 下的所有检查。每个检查起自己的隔离 Rex server，不碰正在用的。需要 jq。
# 用法：./test.sh          全部
#       ./test.sh core     只跑 tests/core.sh
cd "$(dirname "$0")" || exit 1
failed=0
for t in tests/${1:-*}.sh; do
  [ "$(basename "$t")" = lib.sh ] && continue
  sh "$t" >"/tmp/agent-pets.$$.out" 2>&1 && tail -1 "/tmp/agent-pets.$$.out" || { failed=1; cat "/tmp/agent-pets.$$.out"; }
done
rm -f "/tmp/agent-pets.$$.out"
[ $failed = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
