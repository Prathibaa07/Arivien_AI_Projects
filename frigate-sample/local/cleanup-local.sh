#!/usr/bin/env bash
# Stop and clean up the native Linux Arivien setup created by
# local/setup-local.sh. Safe to run again. By default it removes installed
# programs, packages, models, downloads, logs and the local broker container,
# while keeping your cameras, settings, alerts, people and recordings.
#
# Usage: ./local/cleanup-local.sh [OPTIONS]
# Options:
#   --purge         Also delete user data (cameras, settings, alerts, people,
#                   snapshots, recordings) from local/vision and ~/arivien-webcam
#   --keep-models   Keep the downloaded AI models in local/vision/models
#   --casts         Also delete the recorded cast files (vision1/2/3.cast)
#   --images        Also remove this project's unused Docker images
#   --all           Same as --purge --casts --images (full uninstall)
#   --dry-run       Only print what would be removed
#   -h, --help      Show this help
# Guide: docs/local-cleanup.md

set -euo pipefail

usage() {
    sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

PURGE=0
KEEP_MODELS=0
CASTS=0
IMAGES=0
DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --purge) PURGE=1 ;;
        --keep-models) KEEP_MODELS=1 ;;
        --casts) CASTS=1 ;;
        --images) IMAGES=1 ;;
        --all) PURGE=1; CASTS=1; IMAGES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VISION="$REPO/local/vision"
RUN="$HOME/arivien-run"
LEGACY="$HOME/arivien-webcam"
BROKER_NAME="arivien-local-mosquitto"
ENGINE_IMAGE="arivien/engine:0.3.0"
BROKER_IMAGE="eclipse-mosquitto:2"

step() { printf '\n== %s\n' "$1"; }
note() { printf '%s\n' "$1"; }
would_remove() {
    if [ -e "$1" ] || [ -L "$1" ]; then
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "[dry-run] would remove: $1"
        else
            rm -rf -- "$1"
            echo "removed: $1"
        fi
    fi
}

DOCKER=(docker)
DOCKER_OK=0
if command -v docker >/dev/null 2>&1; then
    if docker info >/dev/null 2>&1; then
        DOCKER_OK=1
    elif [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
        DOCKER=(sudo docker)
        DOCKER_OK=1
    fi
fi

# ---------------------------------------------------------------------------
step "Stopping local Arivien processes"
stop_matching() {
    local pattern="$1" pid
    while read -r pid; do
        [ -n "$pid" ] || continue
        [ "$pid" = "$$" ] && continue
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "[dry-run] would stop pid $pid: $pattern"
        else
            kill "$pid" 2>/dev/null || true
        fi
    done < <(pgrep -f "$pattern" 2>/dev/null || true)
}
stop_matching "$VISION/app.py"
stop_matching "$RUN/target/release/arivien-engine --config"
stop_matching "local/vision/app.py"

if [ "$DRY_RUN" -eq 0 ]; then
    sleep 1
    # Anything still alive after a normal TERM gets a second chance only after
    # the user data was already stopped; use KILL for these two known names.
    for pattern in "$VISION/app.py" "$RUN/target/release/arivien-engine --config"; do
        pids="$(pgrep -f "$pattern" 2>/dev/null || true)"
        [ -n "$pids" ] && kill $pids 2>/dev/null || true
    done
fi

# ---------------------------------------------------------------------------
step "Stopping and removing the local MQTT broker"
if [ "$DOCKER_OK" -eq 1 ]; then
    if "${DOCKER[@]}" container inspect "$BROKER_NAME" >/dev/null 2>&1; then
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "[dry-run] would remove container: $BROKER_NAME"
        else
            "${DOCKER[@]}" rm -f "$BROKER_NAME" >/dev/null
            echo "removed container: $BROKER_NAME"
        fi
    else
        note "container $BROKER_NAME is not present"
    fi
else
    note "Docker is not running; skipping broker container cleanup."
fi

# ---------------------------------------------------------------------------
step "Removing installed programs, packages and downloads"
would_remove "$RUN"
would_remove "$VISION/.venv"
would_remove "$VISION/runner"
would_remove "$VISION/__pycache__"
would_remove "$VISION/minicpm.log"
would_remove "${TMPDIR:-/tmp}/arivien-engine.log"
if [ "$KEEP_MODELS" -eq 0 ]; then
    would_remove "$VISION/models"
else
    note "Keeping models in local/vision/models (--keep-models)."
fi

# Leftovers from older manual installs (vision1.cast put files here).
would_remove "$LEGACY/models"
would_remove "$LEGACY/runner"
would_remove "$LEGACY/venv2"
would_remove "$LEGACY/minicpm.log"
would_remove "$LEGACY/logs"

# ---------------------------------------------------------------------------
step "Cleaning logs and runtime data"
if [ "$PURGE" -eq 1 ]; then
    would_remove "$LEGACY"
    would_remove "$VISION/logs"
    would_remove "$VISION/snapshots"
    would_remove "$VISION/sightings"
    would_remove "$VISION/recordings"
    for f in \
        "$VISION/cameras.json" \
        "$VISION/cameras.json.damaged" \
        "$VISION/cameras.one-area.json" \
        "$VISION/settings.json" \
        "$VISION/phone.json" \
        "$VISION/alerts.db" "$VISION/alerts.db-wal" "$VISION/alerts.db-shm" \
        "$VISION/entries.db" "$VISION/entries.db-wal" "$VISION/entries.db-shm" \
        "$VISION/memory.db" "$VISION/memory.db-wal" "$VISION/memory.db-shm" \
        "$VISION/people.db" "$VISION/people.db-wal" "$VISION/people.db-shm" \
        "$VISION/doors.db" "$VISION/doors.db-wal" "$VISION/doors.db-shm" \
        "$VISION/clips.db" "$VISION/clips.db-wal" "$VISION/clips.db-shm"
    do
        would_remove "$f"
    done
else
    echo "Keeping cameras, settings, alerts, people, snapshots and recordings."
    echo "Run with --purge to delete them too."
fi

# ---------------------------------------------------------------------------
if [ "$CASTS" -eq 1 ]; then
    step "Removing cast recordings"
    would_remove "$REPO/vision2.cast"
    would_remove "$VISION/vision3.cast"
    would_remove "$HOME/vision1.cast"
else
    note "Cast recordings are kept. Add --casts to remove vision1/2/3.cast."
fi

# ---------------------------------------------------------------------------
if [ "$IMAGES" -eq 1 ]; then
    step "Removing unused project Docker images"
    if [ "$DOCKER_OK" -eq 1 ]; then
        for image in "$ENGINE_IMAGE" "$BROKER_IMAGE"; do
            if "${DOCKER[@]}" image inspect "$image" >/dev/null 2>&1; then
                if [ "$DRY_RUN" -eq 1 ]; then
                    echo "[dry-run] would remove image: $image"
                else
                    "${DOCKER[@]}" rmi "$image" >/dev/null 2>&1 || \
                        note "image $image is still used by another container; left alone"
                    echo "checked image: $image"
                fi
            fi
        done
    else
        note "Docker is not running; skipping image cleanup."
    fi
fi

# ---------------------------------------------------------------------------
step "Cleanup complete"
if [ "$DRY_RUN" -eq 1 ]; then
    echo "Dry run only; nothing was changed."
else
    echo "Installed setup files are gone. Run local/setup-local.sh to set up again."
    command -v df >/dev/null 2>&1 && df -h "$REPO" | awk 'NR==2 {print "Free space on filesystem: " $4 " (" $5 " used)"}'
fi
echo "See docs/local-cleanup.md for manual system package removal."
