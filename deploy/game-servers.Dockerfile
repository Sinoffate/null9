# The program that restarts game servers. game-servers.sh builds it. The script is part of
# the image, so that nothing in deploy/ can change it later. See docs/decisions/0020.
FROM docker:29-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439
COPY game-servers-restart.sh /restart.sh
ENTRYPOINT ["/bin/sh", "/restart.sh"]
