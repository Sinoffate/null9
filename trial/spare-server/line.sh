# Puts the slow line between spare $2 and main $1, with $3 ms each way.
cd "$(dirname "$0")"; . ./lib.sh; pkill -CONT -f slowline.py; pkill -f slowline.py; sleep .3
nohup python3 slowline.py "$3" 5450 "10.77.0.2$1" 5433 >"$T/line.log" 2>&1 & 
docker rm -f "tunnel-spare$2" >/dev/null
docker create --name "tunnel-spare$2" --network "copy$2" --network-alias main -v "$T/m$2/tunnel:/t:ro" $GT --cert /t/cert.pem --key /t/key.pem --min-tls-version TLS1.3 client --listen 0.0.0.0:5433 --unsafe-listen --target 10.77.0.1:5450 --verify-spki-pin "sha256:$(pin $1)" >/dev/null
docker network connect tailnet "tunnel-spare$2"; docker start "tunnel-spare$2" >/dev/null
