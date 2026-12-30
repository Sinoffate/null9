# pg_auto_failover 2.1: a monitor, two databases. The main is killed. Then the line is cut instead.
docker network create paf >/dev/null 2>&1; docker rm -f mon n1 n2 >/dev/null 2>&1
docker run -d --name mon --network paf paf pg_autoctl create monitor --pgdata mon --hostname mon --auth trust --ssl-self-signed --run >/dev/null
for i in $(seq 40); do docker exec mon psql -qAtc 'select 1' pg_auto_failover >/dev/null 2>&1 && break; sleep .5; done
for n in n1 n2; do docker run -d --name $n --network paf paf pg_autoctl create postgres --pgdata d --hostname $n --auth trust --ssl-self-signed --monitor 'postgres://autoctl_node@mon/pg_auto_failover?sslmode=require' --run >/dev/null; for i in $(seq 60); do docker exec mon pg_autoctl show state --pgdata mon 2>/dev/null | grep -E "$n" | grep -qE "single|secondary" && break; sleep .5; done; done
sleep 3; docker exec mon pg_autoctl show state --pgdata mon; docker exec n1 sh -c 'grep -v "^#" d/pg_hba.conf | grep -v "^$" | grep auto'
