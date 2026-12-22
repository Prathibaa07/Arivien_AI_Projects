#!/usr/bin/env bash
# Set up the Arivien live screen (local/vision/app.py) natively on Linux:
# Python packages, AI models, MiniCPM-V runner, the alert engine, and a
# local MQTT broker in Docker. Safe to run again: finished steps and correct
# downloads are skipped. On first run it installs missing system packages
# (curl, Docker, Python 3.12 from deadsnakes on Ubuntu) using sudo.
#
# Usage: ./local/setup-local.sh [--skip-models] [--skip-runner]
# Guide: docs/local-setup.md (cleanup: docs/local-cleanup.md)

set -euo pipefail

usage() {
    sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

SKIP_MODELS=0
SKIP_RUNNER=0
while [ $# -gt 0 ]; do
    case "$1" in
        --skip-models) SKIP_MODELS=1 ;;
        --skip-runner) SKIP_RUNNER=1 ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VISION="$REPO/local/vision"
RUN="$HOME/arivien-run"
VENV="$VISION/.venv"
ENGINE="$RUN/target/release/arivien-engine"
BROKER_NAME="arivien-local-mosquitto"
BROKER_IMAGE="eclipse-mosquitto:2"
ENGINE_IMAGE="arivien/engine:0.3.0"
REQUIREMENTS="$VISION/requirements-linux.txt"

HF="https://huggingface.co"
CLIP="$HF/Xenova/clip-vit-base-patch16/resolve/main"
MINI="$HF/openbmb/MiniCPM-V-4.7-1B-gguf/resolve/main"
FACE="$HF/opencv"
SEEK="$HF/onnx-community/owlv2-base-patch16-ensemble-ONNX/resolve/main"
LLAMA_TAG="b13368"
LLAMA_URL="https://github.com/ggml-org/llama.cpp/releases/download/$LLAMA_TAG"
LLAMA_ARCHIVE="llama-$LLAMA_TAG-bin-ubuntu-cuda-13.5-x64.tar.gz"
CUDART_ARCHIVE="cudart-llama-$LLAMA_TAG-bin-ubuntu-cuda-13.5-x64.tar.gz"

step() { printf '\n== %s\n' "$1"; }
note() { printf '%s\n' "$1"; }
fail() { printf '\nSTOPPED: %s\n' "$1" >&2; exit 1; }

SUDO=""
if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
fi

python_ok() {
    "$1" -c 'import sys; raise SystemExit(0 if (3, 11) <= sys.version_info[:2] <= (3, 13) else 1)' >/dev/null 2>&1
}

python_has_venv() {
    "$1" -c 'import venv' >/dev/null 2>&1
}

find_python() {
    local name
    for name in python3.12 python3.13 python3.11 python3; do
        if command -v "$name" >/dev/null 2>&1 && python_ok "$name" && python_has_venv "$name"; then
            command -v "$name"
            return 0
        fi
    done
    return 1
}

install_system_packages() {
    local missing=() cmd pkg
    for cmd in curl tar sha256sum; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done
    if ! command -v docker >/dev/null 2>&1; then
        missing+=(docker)
    fi
    if [ "${#missing[@]}" -eq 0 ]; then
        return 0
    fi
    if ! command -v apt-get >/dev/null 2>&1; then
        fail "Missing: ${missing[*]}. Install them with your package manager, then run this script again."
    fi
    [ -n "$SUDO" ] || [ "$(id -u)" -eq 0 ] || fail "sudo is needed to install: ${missing[*]}"
    step "Installing system packages (${missing[*]})"
    $SUDO apt-get update -q
    for cmd in "${missing[@]}"; do
        case "$cmd" in
            docker) pkg="docker.io" ;;
            sha256sum) pkg="coreutils" ;;
            *) pkg="$cmd" ;;
        esac
        $SUDO apt-get install -y -q "$pkg" ca-certificates
    done
    if command -v systemctl >/dev/null 2>&1; then
        $SUDO systemctl enable --now docker >/dev/null 2>&1 || true
    fi
}

install_python312() {
    local osid=""
    [ -r /etc/os-release ] && osid="$(. /etc/os-release && printf '%s' "${ID:-}")"
    [ "$osid" = "ubuntu" ] || fail "Python 3.11-3.13 with venv is needed. Install python3.12 + python3.12-venv, then run this script again."
    [ -n "$SUDO" ] || [ "$(id -u)" -eq 0 ] || fail "sudo is needed to install Python 3.12 (sudo add-apt-repository ...)."
    step "Installing Python 3.12 (Ubuntu deadsnakes PPA)"
    echo "Ubuntu may ask for your password."
    $SUDO apt-get update -q
    $SUDO apt-get install -y -q software-properties-common python3.12 python3.12-venv \
        || {
            $SUDO add-apt-repository -y ppa:deadsnakes/ppa
            $SUDO apt-get update -q
            $SUDO apt-get install -y -q python3.12 python3.12-venv
        }
}

# ---------------------------------------------------------------------------
step "Checking this PC"
[ "$(uname -s)" = "Linux" ] || fail "This script is for Linux only."
[ "$(uname -m)" = "x86_64" ] || fail "This script is for x86_64 Linux only (the runner is an x64 build)."

install_system_packages

PY="$(find_python || true)"
if [ -z "$PY" ]; then
    if command -v python3.12 >/dev/null 2>&1 && python_ok python3.12 && ! python_has_venv python3.12; then
        [ -n "$SUDO" ] || fail "python3.12-venv is needed. Install it (sudo apt install python3.12-venv) and run this script again."
        step "Installing python3.12-venv"
        $SUDO apt-get update -q && $SUDO apt-get install -y -q python3.12-venv
        PY="$(find_python || true)"
    fi
fi
if [ -z "$PY" ]; then
    install_python312
    PY="$(find_python || true)"
fi
[ -n "$PY" ] || fail "Python 3.11, 3.12 or 3.13 with venv is needed, but none was found after installation."
note "Python: $("$PY" --version) ($PY)"

# Add the user to the docker group for future logins, and use sudo docker for
# this run if the group change is not active yet (newgrp does not exist on
# every Ubuntu install - vision1.cast tried it).
if [ "$(id -u)" -ne 0 ]; then
    if command -v usermod >/dev/null 2>&1; then
        $SUDO usermod -aG docker "$USER" >/dev/null 2>&1 || true
    fi
fi
DOCKER=(docker)
if ! docker info >/dev/null 2>&1; then
    if [ "$(id -u)" -eq 0 ]; then
        fail "Docker is not running. Start Docker and run this script again."
    elif command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
        DOCKER=(sudo docker)
        note "Docker group is not active in this terminal yet; using 'sudo docker' for setup."
        note "Log out and back in once so plain 'docker' works from now on."
    else
        if command -v systemctl >/dev/null 2>&1; then
            $SUDO systemctl start docker >/dev/null 2>&1 || true
        fi
        if command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
            DOCKER=(sudo docker)
        else
            fail "Docker is not running, or this user cannot use it. Start Docker (or add this user to the docker group) and run this script again."
        fi
    fi
fi

GPU=0
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi >/dev/null 2>&1; then
    GPU=1
    echo "GPU: $(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)"
else
    echo "No working NVIDIA GPU found. The app will run on the CPU (slow); MiniCPM-V descriptions stay off."
fi

# Installed footprint is ~5 GB (venv ~0.6 GB, models ~2.6 GB, runner ~0.9 GB),
# plus temporary download/extract headroom.  Older versions installed into
# ~/arivien-webcam; cleanup removes those leftovers too.
NEED_MB=0
[ -d "$VENV/lib" ] || NEED_MB=$((NEED_MB + 1500))
if [ "$SKIP_MODELS" -eq 0 ] && [ ! -f "$VISION/models/minicpm/eyes.gguf" ]; then
    NEED_MB=$((NEED_MB + 4000))
fi
if [ "$SKIP_RUNNER" -eq 0 ] && [ "$GPU" -eq 1 ] && [ ! -x "$VISION/runner/llama-server" ]; then
    NEED_MB=$((NEED_MB + 1800))
fi
if [ "$NEED_MB" -gt 0 ]; then
    FREE_MB="$(df -Pm "$REPO" | awk 'NR==2 {print $4}')"
    [ "${FREE_MB:-0}" -ge "$NEED_MB" ] || fail "At least ${NEED_MB} MB of free disk space is needed (found ${FREE_MB:-0} MB). Free space and run this script again."
fi

# ---------------------------------------------------------------------------
step "Python packages"
if [ ! -x "$VENV/bin/python" ]; then
    echo "creating: local/vision/.venv"
    "$PY" -m venv "$VENV"
fi
if [ ! -f "$REQUIREMENTS" ]; then
    # Linux uses onnxruntime (CPU/DirectML is Windows-only).
    sed 's/^onnxruntime-directml.*/onnxruntime/' "$VISION/requirements.txt" > "$REQUIREMENTS"
fi
"$VENV/bin/python" -m pip install -q --disable-pip-version-check -r "$REQUIREMENTS" \
    || fail "The Python packages did not install. Check the internet connection and run this script again."
echo "Python packages are ready."

# ---------------------------------------------------------------------------
download() {  # url, destination, sha256
    local url="$1" dest="$2" sha="$3" got
    if [ -f "$dest" ] && [ "$(sha256sum "$dest" | awk '{print $1}')" = "$sha" ]; then
        echo "already here: ${dest#"$REPO"/}"
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    rm -f "$dest.part"
    echo "downloading: ${dest#"$REPO"/}"
    curl -fL --retry 3 --retry-delay 2 --progress-bar -o "$dest.part" "$url" \
        || fail "Could not download ${dest##*/}. Check the internet connection and run this script again."
    got="$(sha256sum "$dest.part" | awk '{print $1}')"
    if [ "$got" != "$sha" ]; then
        rm -f "$dest.part"
        fail "${dest##*/} did not match its checksum, so it was deleted. Run this script again."
    fi
    mv -f "$dest.part" "$dest"
}

if [ "$SKIP_MODELS" -eq 0 ]; then
    step "AI models (about 2.6 GB the first time)"
    download "$HF/onnx-community/rfdetr_medium-ONNX/resolve/main/onnx/model.onnx" \
        "$VISION/models/rfdetr_m.onnx" \
        768928acf337ac86d069c9d55a929e11e563c1e1d272a3ffc9366248d66b2654
    download "$CLIP/onnx/vision_model_fp16.onnx" \
        "$VISION/models/clip/vision.onnx" \
        3e261924f7d66d04f10bb131f7f212162d9ee82199544771aa2dd318bb7e2b7b
    download "$CLIP/onnx/text_model_fp16.onnx" \
        "$VISION/models/clip/text.onnx" \
        9e423931894ecbfc018894006883082edf010fce63f9cba02ffb6659582d8101
    download "$CLIP/tokenizer.json" \
        "$VISION/models/clip/tokenizer.json" \
        72ed5c96db5729294468543e4bc75fce14ca63f58e37300290189ba1c1e52b85
    download "$FACE/face_detection_yunet/resolve/main/face_detection_yunet_2023mar.onnx" \
        "$VISION/models/face/find.onnx" \
        8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4
    download "$FACE/face_recognition_sface/resolve/main/face_recognition_sface_2021dec.onnx" \
        "$VISION/models/face/know.onnx" \
        0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79
    download "$SEEK/onnx/model_fp16.onnx" \
        "$VISION/models/seek/model.onnx" \
        694e2ae55306381ec0643edeb272ba6a4987820cb578ff38323210bc89fdb96d
    download "$SEEK/tokenizer.json" \
        "$VISION/models/seek/tokenizer.json" \
        e277946093d72c7748281a6a344d6c79a5226c48954d6797dc36984aea23ac60
    download "$MINI/MiniCPM-V-4_7-1B-Q4_K_M.gguf" \
        "$VISION/models/minicpm/model.gguf" \
        f18f594747e5317ab490cff9c06339c9cfb89acbe2f02ebc48a4e167bc23576d
    download "$MINI/mmproj-model-f16.gguf" \
        "$VISION/models/minicpm/eyes.gguf" \
        fb9cc047a3cdad5317fd8433a4aeda2d22f00f02ca4bd93b34ad84165b25a900
    rm -f "$VISION/models"/*.part "$VISION/models"/*/*.part
else
    note "Skipping AI model downloads (--skip-models)."
fi

# ---------------------------------------------------------------------------
if [ "$SKIP_RUNNER" -eq 0 ] && [ "$GPU" -eq 1 ]; then
    step "MiniCPM-V runner (llama.cpp $LLAMA_TAG, CUDA 13.5 x64, about 670 MB the first time)"
    mkdir -p "$VISION/runner"
    if [ ! -x "$VISION/runner/llama-server" ] || [ ! -f "$VISION/runner/libggml-cuda.so" ] || [ ! -f "$VISION/runner/libcudart.so.13" ]; then
        TMP="$(mktemp -d)"
        trap 'rm -rf "$TMP"' EXIT
        mkdir -p "$TMP/runner"
        for archive in "$LLAMA_ARCHIVE" "$CUDART_ARCHIVE"; do
            echo "downloading: $archive"
            curl -fL --retry 3 --retry-delay 2 --progress-bar -o "$TMP/$archive" "$LLAMA_URL/$archive" \
                || fail "Could not download $archive. Check the internet connection and run this script again."
            tar -xzf "$TMP/$archive" -C "$TMP/runner" --strip-components=1 \
                || fail "Could not unpack $archive. Run this script again."
        done
        cp -a "$TMP/runner/." "$VISION/runner/"
        rm -rf "$TMP"
        trap - EXIT
        chmod +x "$VISION/runner"/llama-* "$VISION/runner/llama" "$VISION/runner/ggml-rpc-server" 2>/dev/null || true
        echo "runner is ready."
    else
        echo "already here: local/vision/runner"
    fi
else
    if [ "$GPU" -eq 1 ]; then
        note "Skipping MiniCPM-V runner (--skip-runner)."
    else
        note "No NVIDIA GPU: skipping the CUDA MiniCPM-V runner (descriptions stay off; alerts work)."
    fi
fi

# ---------------------------------------------------------------------------
step "Alert engine"
mkdir -p "$RUN/data" "$RUN/target/release"
if [ ! -x "$ENGINE" ]; then
    GOT=0
    if "${DOCKER[@]}" image inspect "$ENGINE_IMAGE" >/dev/null 2>&1 || "${DOCKER[@]}" pull "$ENGINE_IMAGE" >/dev/null 2>&1; then
        CID="$("${DOCKER[@]}" create "$ENGINE_IMAGE")"
        if "${DOCKER[@]}" cp "$CID:/usr/local/bin/arivien-engine" "$ENGINE"; then
            chmod +x "$ENGINE"
            GOT=1
            echo "engine copied from Docker image $ENGINE_IMAGE"
        fi
        "${DOCKER[@]}" rm "$CID" >/dev/null 2>&1 || true
    fi
    if [ "$GOT" = 0 ] && command -v cargo >/dev/null 2>&1; then
        echo "Building the alert engine (a few minutes the first time)..."
        (cd "$REPO/engine" && CARGO_TARGET_DIR="$RUN/target" cargo build --release --locked --bin arivien-engine) \
            || fail "The alert engine did not build. The lines above say why."
        GOT=1
    fi
    [ "$GOT" = 1 ] || fail "Could not get arivien-engine. Install Rust (or pull the Docker image $ENGINE_IMAGE), then run this script again."
else
    echo "already here: ~/arivien-run/target/release/arivien-engine"
fi

# ---------------------------------------------------------------------------
step "Broker and engine config"
"$PY" - "$VISION/engine.yml" "$RUN/arivien.local.yml" "$RUN/data/vision.db" <<'PY'
import pathlib, sys
src, dst, db = sys.argv[1:]
text = pathlib.Path(src).read_text(encoding="utf-8")
pathlib.Path(dst).write_text(text.replace("__DB__", db), encoding="utf-8")
PY
printf 'listener 1883 0.0.0.0\nallow_anonymous true\npersistence false\n' > "$RUN/mosquitto.conf"
"$ENGINE" --config "$RUN/arivien.local.yml" --check \
    || fail "The generated engine config is not valid. Check local/vision/engine.yml."

if "${DOCKER[@]}" container inspect "$BROKER_NAME" >/dev/null 2>&1; then
    "${DOCKER[@]}" start "$BROKER_NAME" >/dev/null
else
    "${DOCKER[@]}" run -d --name "$BROKER_NAME" --restart unless-stopped \
        -p 127.0.0.1:1883:1883 \
        -v "$RUN/mosquitto.conf:/mosquitto/config/mosquitto.conf:ro" \
        "$BROKER_IMAGE" >/dev/null
fi
echo "broker $BROKER_NAME is running on 127.0.0.1:1883"

# The Docker Compose stack has its own engine on port 8080. It blocks the local one.
COMPOSE_ENGINE="$("${DOCKER[@]}" ps --filter "label=com.docker.compose.service=arivien" --format '{{.Names}}' | head -n 1 || true)"
if [ -n "$COMPOSE_ENGINE" ]; then
    echo
    echo "NOTE: the Docker Compose engine ($COMPOSE_ENGINE) is running."
    echo "      It uses port 8080 and needs a login. Stop it before you start the local engine:"
    echo "      docker compose stop arivien"
fi

chmod +x "$REPO/local/start-local.sh" "$REPO/local/cleanup-local.sh" "$REPO/local/vision/start.sh" 2>/dev/null || true

# ---------------------------------------------------------------------------
step "Setup complete"
echo "Start the alert engine and the live screen (keep this terminal open):"
if [ "$GPU" -eq 1 ]; then
    echo "  $REPO/local/start-local.sh"
else
    echo "  $REPO/local/start-local.sh --cpu"
fi
echo
echo "Then open http://localhost:8090 in your browser."
echo "To remove installed files later, see docs/local-cleanup.md or run:"
echo "  $REPO/local/cleanup-local.sh"
