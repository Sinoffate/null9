# Builds the Null9 server. Run from the top folder, because it also needs call-keys
# and the patch notes, for the version:
# docker build -t null9-server -f server/Dockerfile .
FROM rust:1.100.1-slim-bookworm@sha256:47145dcd375f5f2a29b245a79009b5a341c6001cf42e9bff5f5e5ab9f4abf16a AS build
WORKDIR /build/server
COPY call-keys ../call-keys
COPY app/CHANGELOG.md ../app/CHANGELOG.md
COPY server .
RUN cargo build --release --locked && cp target/release/null9-server /null9-server \
    && mkdir /files

# No shell or package manager. Can run read-only and as any user. It writes only to
# the folder in NULL9_FILES_DIR, when that is set.
FROM gcr.io/distroless/cc-debian12:nonroot@sha256:9dac0a79194e45a7da0158a9c6da57b217585af0786db3845d1f0ec1a0dd182f
COPY --from=build /null9-server /null9-server
# A new volume mounted here takes over this owner, so that the server can write to it.
COPY --from=build --chown=nonroot:nonroot /files /files
ENV NULL9_LISTEN=0.0.0.0:8080
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=6s --start-period=30s CMD ["/null9-server", "healthcheck"]
ENTRYPOINT ["/null9-server"]
