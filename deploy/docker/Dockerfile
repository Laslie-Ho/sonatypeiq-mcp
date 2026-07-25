# syntax=docker/dockerfile:1.7

# ---- Build stage -----------------------------------------------------------
ARG GO_VERSION=1.26
ARG ALPINE_VERSION=3.22
FROM --platform=$BUILDPLATFORM golang:${GO_VERSION}-alpine AS builder

WORKDIR /src

ARG GOPROXY=https://goproxy.cn,direct
ARG ADDITIONAL_CA_CERT_BASE64=

# Optional DER certificate encoded as one-line base64. This keeps builds
# portable in enterprise environments that inspect outbound TLS.
RUN if [ -n "${ADDITIONAL_CA_CERT_BASE64}" ]; then \
      { \
        echo "-----BEGIN CERTIFICATE-----"; \
        echo "${ADDITIONAL_CA_CERT_BASE64}" | fold -w 64; \
        echo "-----END CERTIFICATE-----"; \
      } > /usr/local/share/ca-certificates/additional-build-ca.crt; \
      update-ca-certificates; \
    fi

COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod \
    GOPROXY="${GOPROXY}" go mod download

COPY . .

ARG TARGETOS
ARG TARGETARCH
ARG BUILD_TAGS=

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    GOPROXY="${GOPROXY}" \
    CGO_ENABLED=0 GOOS="${TARGETOS:-linux}" GOARCH="${TARGETARCH:-amd64}" \
    go build -tags "${BUILD_TAGS}" -trimpath -ldflags="-s -w" \
    -o /out/sonatypeiq-mcp .

# ---- Test stage ------------------------------------------------------------
# Run with:
# docker build --target test -f deploy/docker/Dockerfile .
FROM builder AS test

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    GOPROXY="${GOPROXY}" go test -timeout 2m ./...

# ---- Runtime stage ---------------------------------------------------------
ARG ALPINE_VERSION
FROM alpine:${ALPINE_VERSION}

RUN addgroup -S -g 10001 mcp \
    && adduser -S -D -H -u 10001 -G mcp mcp \
    && mkdir -p /data/.sonatypeiq-mcp/uploads /data/downloads \
    && chown -R mcp:mcp /data

ENV HOME=/data \
    ZONEINFO=/usr/share/zoneinfo.zip

COPY --from=builder /out/sonatypeiq-mcp /usr/local/bin/sonatypeiq-mcp
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder /usr/local/go/lib/time/zoneinfo.zip /usr/share/zoneinfo.zip
COPY --chmod=0755 deploy/docker/entrypoint.sh /usr/local/bin/entrypoint.sh

EXPOSE 8080 9991 6669
VOLUME ["/data"]

USER mcp:mcp

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["--transport", "http", "--port", "8080", "--metrics-port", "9991"]
