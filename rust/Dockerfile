# Multi-stage minimal Dockerfile for XuanSiDesk Rust Signaling / STUN / Zero-Trust Relay Server
FROM rust:1.85-slim AS builder

RUN apt-get update && apt-get install -y --no-install-recommends protobuf-compiler pkg-config && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY proto ./proto
COPY rust ./rust

WORKDIR /src/rust
RUN cargo build -p xuansi-server --release

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=builder /src/rust/target/release/xuansi-server /usr/local/bin/xuansi-server

# 21116/tcp: HTTP/WebSocket Signaling & /health
# 21117/udp: STUN Public Endpoint Reflection & Zero-Trust Encrypted Relay
EXPOSE 21116/tcp 21117/udp

ENV RUST_LOG=xuansi_server=info
ENTRYPOINT ["/usr/local/bin/xuansi-server"]
