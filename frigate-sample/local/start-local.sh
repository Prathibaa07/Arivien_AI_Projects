#!/usr/bin/env bash
# Start the local Arivien alert engine (in the background) and the live screen
# (in this terminal). Starts the local MQTT broker too when it is not running,
# and stops the engine it started when you press Ctrl+C.
#
# Usage: ./local/start-local.sh [--cpu] [--port 8090] [--engine-port 8080]
# Guide: docs/local-setup.md

set -euo pipefail

usage() {
    sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

CPU=0
APP_PORT=8090
ENGINE_PORT=8080
while [ $# -gt 0 ]; do
    case "$1" in
        --cpu) CPU=1 ;;
        --port)
            [ $# -ge 2 ] || { echo "--port needs a number" >&2; exit 2; }
            APP_PORT="$2"; shift ;;
        --engine-port)
            [ $# -ge 2 ] || { echo "--engine-port needs a number" >&2; exit 2; }
            ENGINE_PORT="$2"; shift ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

case "$APP_PORT$ENGINE_PORT" in
    *[!0-9]*) echo "Ports must be numbers." >&2; exit 2 ;;
esac

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VISION="$REPO/local/vision"
RUN="$HOME/arivien-run"
VENV="$VISION/.venv"
ENGINE="$RUN/target/release/arivien-engine"
CONFIG="$RUN/arivien.local.yml"
BROKER_NAME="arivien-local-mosquitto"
BROKER_IMAGE="eclipse-mosquitto:2"

fail() { printf '\nSTOPPED: %s\n' "$1" >&2; exit 1; }

[ -x "$VENV/bin/python" ] || fail "the Python environment is missing. Run: $REPO/local/setup-local.sh"
[ -f "$VISION/app.py" ] || fail "local/vision/app.py is missing."
[ -x "$ENGINE" ] || fail "the alert engine is missing. Run: $REPO/local/setup-local.sh"
[ -f "$CONFIG" ] || fail "the engine config is missing. Run: $REPO/local/setup-local.sh"

DOCKER=(docker)
if ! docker info >/dev/null 2>&1; then
    if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
        DOCKER=(sudo docker)
    else
        fail "Docker is not running, or this user cannot use it."
    fi
fi

# Make sure the broker is up.
if "${DOCKER[@]}" container inspect "$BROKER_NAME" >/dev/null 2>&1; then
    "${DOCKER[@]}" start "$BROKER_NAME" >/dev/null
else
    [ -f "$RUN/mosquitto.conf" ] || fail "the broker config is missing. Run: $REPO/local/setup-local.sh"
    "${DOCKER[@]}" run -d --name "$BROKER_NAME" --restart unless-stopped \
        -p 127.0.0.1:1883:1883 \
        -v "$RUN/mosquitto.conf:/mosquitto/config/mosquitto.conf:ro" \
        "$BROKER_IMAGE" >/dev/null
fi

ENGINE_PID=""
cleanup() {
    if [ -n "$ENGINE_PID" ] && kill -0 "$ENGINE_PID" 2>/dev/null; then
        echo
        echo "Stopping the alert engine (pid $ENGINE_PID)..."
        kill "$ENGINE_PID" 2>/dev/null || true
        wait "$ENGINE_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

if curl -fsS -m 2 "http://127.0.0.1:$ENGINE_PORT/healthz" >/dev/null 2>&1; then
    echo "Alert engine is already running on http://127.0.0.1:$ENGINE_PORT"
else
    COMPOSE_ENGINE="$("${DOCKER[@]}" ps --filter "label=com.docker.compose.service=arivien" --format '{{.Names}}' | head -n 1 || true)"
    if [ -n "$COMPOSE_ENGINE" ]; then
        fail "the Docker Compose engine ($COMPOSE_ENGINE) is using port 8080. Stop it first: docker compose stop arivien"
    fi
    echo "Starting alert engine: http://127.0.0.1:$ENGINE_PORT (log: $RUN/engine.log)"
    "$ENGINE" --config "$CONFIG" --host 127.0.0.1 --port "$ENGINE_PORT" > "$RUN/engine.log" 2>&1 &
    ENGINE_PID=$!
    READY=0
    for _ in $(seq 1 40); do
        if curl -fsS -m 1 "http://127.0.0.1:$ENGINE_PORT/healthz" >/dev/null 2>&1; then
            READY=1
            break
        fi
        if ! kill -0 "$ENGINE_PID" 2>/dev/null; then
            break
        fi
        sleep 0.5
    done
    if [ "$READY" -ne 1 ]; then
        echo
        echo "--- $RUN/engine.log ---" >&2
        tail -n 30 "$RUN/engine.log" >&2 || true
        fail "the alert engine did not start. Read the lines above."
    fi
fi

echo "Live screen: http://localhost:$APP_PORT"
APP_ARGS=(--home "$VISION" --port "$APP_PORT" --engine "http://127.0.0.1:$ENGINE_PORT")
[ "$CPU" -eq 1 ] && APP_ARGS+=(--cpu)
exec "$VENV/bin/python" "$VISION/app.py" "${APP_ARGS[@]}"
