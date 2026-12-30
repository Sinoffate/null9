# main, spare; the rest comes from the environment
cd "$(dirname "$0")"; . ./lib.sh; m=$1 s=$2
pgrep -f "[s]lowline.py" >/dev/null && [ "$(sql $m "select count(*) from pg_stat_replication")" = 1 ] || bash again.sh $m $s 10 >/dev/null
export MAIN=$(ip $m):7879 SPARE=$(ip $s):7879 CUT="pkill -STOP -f '[s]lowline.py'" TAKE="docker kill trial$m-server-1 trial$m-database-1 trial$m-livekit-1 >/dev/null; pkill -KILL -f '[s]lowline.py'; bash /tmp/t/trial/takeover.sh $s"
cd $T/ro/server; NO_PROXY='*' no_proxy='*' timeout 90 $T/target/debug/build/null9-server/*/out/api-* call_on_a_spare --exact spare::call_on_a_spare --nocapture 2>&1 | grep -vE "^$|running|^  \\$ (pkill|docker)"
