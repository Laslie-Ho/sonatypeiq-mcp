#!/bin/sh
set -eu

# Sonatype Lifecycle commonly uses HTTP Basic authentication. Keep the
# username/password interface convenient without placing credentials in the
# process arguments. An explicitly supplied Authorization value always wins.
if [ -z "${MCP__AUTH__BACKEND__STATIC__BEARER_TOKEN:-}" ] \
    && [ -n "${SONATYPE_IQ_USERNAME:-}" ]; then
    basic_token="$(
        printf '%s:%s' "${SONATYPE_IQ_USERNAME}" "${SONATYPE_IQ_PASSWORD:-}" \
            | base64 \
            | tr -d '\r\n'
    )"
    export MCP__AUTH__BACKEND__STATIC__BEARER_TOKEN="Basic ${basic_token}"
fi

mkdir -p "${HOME}/.sonatypeiq-mcp/uploads" "${MCP__RUNTIME__DOWNLOAD_DIR:-/data/downloads}"

exec /usr/local/bin/sonatypeiq-mcp "$@"
