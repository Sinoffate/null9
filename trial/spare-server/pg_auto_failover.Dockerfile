FROM ubuntu:24.04
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends postgresql-16 postgresql-16-auto-failover pg-auto-failover-cli ssl-cert iproute2 >/dev/null
ENV PATH=/usr/lib/postgresql/16/bin:/usr/bin:/bin HOME=/var/lib/postgresql
USER postgres
WORKDIR /var/lib/postgresql
