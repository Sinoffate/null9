# The helper that installs updates of the server. app-updates.sh builds it from the top
# folder. The script and the keys are part of the image, which nothing it installs can
# change. See docs/decisions/0012.
FROM docker:29-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439
# These two check and read what was downloaded, so their hashes are fixed.
RUN cd /tmp \
    && wget -q https://github.com/jedisct1/minisign/releases/download/0.12/minisign-0.12-linux.tar.gz \
    && echo "9a599b48ba6eb7b1e80f12f36b94ceca7c00b7a5173c95c3efc88d9822957e73  minisign-0.12-linux.tar.gz" | sha256sum -c \
    && tar -xzf minisign-0.12-linux.tar.gz minisign-linux/x86_64/minisign \
    && install -m 755 minisign-linux/x86_64/minisign /usr/local/bin/ \
    && wget -q https://github.com/jqlang/jq/releases/download/jq-1.8.1/jq-linux-amd64 \
    && echo "020468de7539ce70ef1bceaf7cde2e8c4f2ca6c3afb84642aabc5c97d9fc2a0d  jq-linux-amd64" | sha256sum -c \
    && install -m 755 jq-linux-amd64 /usr/local/bin/jq \
    && rm -r /tmp/*
# Only test_updates.py changes this.
ARG KEYS=app/release-keys
# Only the .pub files, as .dockerignore says. With a * here, Docker would look through all of
# deploy/, and stop at backups/ for anyone but root.
COPY ${KEYS}/ /keys/
COPY deploy/updater/update.sh deploy/try-update.sh /
ENTRYPOINT ["/bin/sh", "/update.sh"]
