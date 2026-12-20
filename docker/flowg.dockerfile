# syntax=docker/dockerfile:1.7-labs

ARG DEBIAN_RELEASE="trixie"
ARG DISTROLESS_RELEASE="debian13"

ARG UPX_VERSION="4.2.4"
ARG UPX_OS="linux"

# release or debug (adds the pprof endpoints on the management port)
ARG BUILD_PROFILE="release"

##############################
## SOURCES FILES
##############################

## Golang sources
FROM scratch AS sources-go

ADD third-party /src/third-party

ADD VERSION.txt /src/VERSION.txt
ADD api /src/api
ADD cmd /src/cmd
ADD pkg /src/pkg

ADD \
  --exclude=internal/utils/langs/vrl/rust-crate \
  internal/ /src/internal/

ADD \
  --exclude=web/app \
  web /src/web

ADD go.mod go.sum /src/

## JS sources
FROM scratch AS sources-js

ADD VERSION.txt /src/VERSION.txt
ADD web/app /src/web/app

## VRL sources
FROM scratch AS sources-rust-vrl

ADD internal/utils/langs/vrl/rust-crate /src/internal/utils/langs/vrl/rust-crate
ADD scripts/build/prepare-rust-crate-for-cgo.sh /src/scripts/build/prepare-rust-crate-for-cgo.sh

##############################
## BUILD RUST DEPENDENCIES
##############################

## VRL
FROM rust:1.96-slim-${DEBIAN_RELEASE} AS builder-rust-vrl

RUN rustup component add llvm-tools

RUN mkdir -p /workspace/internal/utils/langs/vrl/rust-crate
WORKDIR /workspace/internal/utils/langs/vrl/rust-crate

COPY --from=sources-rust-vrl /src/internal/utils/langs/vrl/rust-crate/Cargo.toml .
COPY --from=sources-rust-vrl /src/internal/utils/langs/vrl/rust-crate/Cargo.lock .
RUN mkdir src \
    && echo "// dummy file" > src/lib.rs \
    && cargo build

COPY --from=sources-rust-vrl /src /workspace
RUN cargo build --release && sh /workspace/scripts/build/prepare-rust-crate-for-cgo.sh .
RUN cargo test

##############################
## BUILD JS DEPENDENCIES
##############################

FROM node:26-${DEBIAN_RELEASE}-slim AS builder-js

RUN set -ex && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
        gettext \
      && \
    rm -rf /var/lib/apt/lists/*

RUN mkdir -p /workspace/web/app
WORKDIR /workspace/web/app

COPY --from=sources-js /src/web/app/package.json /workspace/web/app
COPY --from=sources-js /src/web/app/package-lock.json /workspace/web/app
RUN npm i

COPY --from=sources-js /src /workspace
RUN npm run lint
RUN NODE_ENV="production" npm run build

##############################
## BUILD GO CODE
##############################

FROM golang:1.27-${DEBIAN_RELEASE} AS builder-go
ARG TARGETARCH
ARG UPX_VERSION
ARG UPX_OS
ARG BUILD_PROFILE

RUN set -ex && \
    apt update && \
    apt install -y --no-install-recommends \
        build-essential \
        curl \
        ca-certificates \
      && \
    rm -rf /var/lib/apt/lists/*

ADD https://github.com/upx/upx/releases/download/v${UPX_VERSION}/upx-${UPX_VERSION}-${TARGETARCH}_${UPX_OS}.tar.xz /tmp/upx.tar.xz
RUN set -ex && \
    tar -xvf /tmp/upx.tar.xz && \
    mv upx-${UPX_VERSION}-${TARGETARCH}_${UPX_OS}/upx /usr/local/bin/ && \
    rm -rf /tmp/upx.tar.xz upx-${UPX_VERSION}-${TARGETARCH}_${UPX_OS}

RUN mkdir -p /workspace
WORKDIR /workspace

COPY --from=sources-go /src/go.mod .
COPY --from=sources-go /src/go.sum .
RUN go mod download

COPY --from=sources-go /src /workspace
COPY --from=builder-rust-vrl /workspace/internal/utils/langs/vrl/rust-crate/target/native/libflowg_vrl.a /workspace/internal/utils/langs/vrl/rust-crate/target/native/libflowg_vrl.a
COPY --from=builder-js /workspace/web/app/dist /workspace/web/public

RUN go generate ./...
RUN CGO_ENABLED=1 \
    CGO_CFLAGS="-I/workspace/third-party/foundationdb/7.3.77/include" \
    CGO_LDFLAGS="-L/workspace/third-party/foundationdb/7.3.77/lib/linux/$(go env GOARCH)" \
    LD_LIBRARY_PATH="/workspace/third-party/foundationdb/7.3.77/lib/linux/$(go env GOARCH)" \
    go test -timeout 500ms -v ./...
RUN case "${BUILD_PROFILE}" in \
      release) tags="" ;; \
      debug) tags="debug" ;; \
      *) echo "unknown BUILD_PROFILE: ${BUILD_PROFILE}" >&2 && exit 1 ;; \
    esac && \
    CGO_ENABLED=1 \
    CGO_CFLAGS="-I/workspace/third-party/foundationdb/7.3.77/include" \
    CGO_LDFLAGS="-L/workspace/third-party/foundationdb/7.3.77/lib/linux/$(go env GOARCH)" \
    go build -tags "${tags}" -ldflags="-s -w" -o bin/ ./cmd/...
RUN upx bin/*

##############################
## STAGE RUNTIME FILESYSTEM
##############################

FROM debian:${DEBIAN_RELEASE}-slim AS staging
ARG TARGETARCH

COPY --from=sources-go /src/third-party/foundationdb/7.3.77 /tmp/foundationdb

RUN set -ex && \
    triplet="$(uname -m)-linux-gnu" && \
    mkdir -p /staging/data "/staging/lib/${triplet}" && \
    cp "/tmp/foundationdb/lib/linux/${TARGETARCH}/libfdb_c.so" "/staging/lib/${triplet}/libfdb_c.so" && \
    cp "/usr/lib/${triplet}/libz.so.1" "/staging/lib/${triplet}/" && \
    cp "/usr/lib/${triplet}/liblzma.so.5" "/staging/lib/${triplet}/" && \
    chmod 0755 "/staging/lib/${triplet}"/* && \
    cp -r /tmp/foundationdb/share/licenses /staging/licenses

##############################
## FINAL ARTIFACT
##############################

FROM gcr.io/distroless/cc-${DISTROLESS_RELEASE}:latest AS runner

COPY --from=builder-go /workspace/bin/flowg-server /usr/local/bin/flowg-server
COPY --from=builder-go /workspace/bin/flowg-health /usr/local/bin/flowg-health

COPY --from=staging /staging/lib/ /usr/lib/
COPY --from=staging /staging/licenses /usr/local/share/licenses/foundationdb

COPY --from=staging --chown=10001:10001 /staging/data /data
VOLUME /data
USER 10001:10001

ENV FLOWG_SECRET_KEY=""
ENV FLOWG_VERBOSE=false

ENV FLOWG_HTTP_BIND_ADDRESS=":5080"
ENV FLOWG_HTTP_TLS_ENABLED=false
ENV FLOWG_HTTP_TLS_CERT=""
ENV FLOWG_HTTP_TLS_KEY=""

ENV FLOWG_MGMT_BIND_ADDRESS=":9113"
ENV FLOWG_MGMT_TLS_ENABLED=false
ENV FLOWG_MGMT_TLS_CERT=""
ENV FLOWG_MGMT_TLS_KEY=""

ENV FLOWG_SYSLOG_PROTOCOL="udp"
ENV FLOWG_SYSLOG_BIND_ADDRESS=":5514"
ENV FLOWG_SYSLOG_ALLOW_ORIGINS=""
ENV FLOWG_SYSLOG_TLS_ENABLED=false
ENV FLOWG_SYSLOG_TLS_CERT=""
ENV FLOWG_SYSLOG_TLS_KEY=""
ENV FLOWG_SYSLOG_TLS_AUTH=false

ENV FLOWG_BADGER_AUTH_DIR="/data/auth"
ENV FLOWG_BADGER_CONFIG_DIR="/data/config"
ENV FLOWG_BADGER_LOG_DIR="/data/logs"

ENTRYPOINT ["/usr/local/bin/flowg-server"]
CMD []

HEALTHCHECK --interval=5s --timeout=1s --retries=3 CMD ["/usr/local/bin/flowg-health", "--pid", "1"]
