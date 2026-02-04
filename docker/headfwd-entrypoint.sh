#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${HEADFWD_PROXY_URL:-}" && -z "${PROXY_URL:-}" ]]; then
  export PROXY_URL="$HEADFWD_PROXY_URL"
fi

if [[ -n "${HEADFWD_AUTO_REGISTER:-}" && -z "${AUTO_REGISTER:-}" ]]; then
  export AUTO_REGISTER="$HEADFWD_AUTO_REGISTER"
fi

if [[ -n "${HEADFWD_UPDATE_SERVER_URL:-}" && -z "${UPDATE_SERVER_URL:-}" ]]; then
  export UPDATE_SERVER_URL="$HEADFWD_UPDATE_SERVER_URL"
fi

if [[ -n "${HEADFWD_FORCE_UPDATE_SERVER_URL:-}" && -z "${FORCE_UPDATE_SERVER_URL:-}" ]]; then
  export FORCE_UPDATE_SERVER_URL="$HEADFWD_FORCE_UPDATE_SERVER_URL"
fi

/usr/local/bin/headfwd-sidecar &

exec "$@"
