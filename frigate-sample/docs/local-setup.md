# Local Linux setup (native, no Docker Compose)

This guide explains how to run the Arivien live screen and alert engine directly
on x86_64 Linux, matching the commands recorded in `vision1.cast`,
`vision2.cast` and `vision3.cast` but with the missing steps automated.

- Setup script: `local/setup-local.sh`
- Start script: `local/start-local.sh` (also `local/vision/start.sh`)
- Cleanup script: `local/cleanup-local.sh` ([cleanup guide](local-cleanup.md))
- Screen: <http://localhost:8090> · Engine page: <http://localhost:8080>

## Quick start

From the repository folder:

```bash
cd ~/arivien-vision
chmod +x local/setup-local.sh local/start-local.sh local/cleanup-local.sh local/vision/start.sh
./local/setup-local.sh
./local/start-local.sh          # with an NVIDIA GPU
./local/start-local.sh --cpu    # without one (slower)
```

Open <http://localhost:8090>. Keep the start terminal open; press **Ctrl+C** to
stop the live screen, and the script also stops the alert engine it started.
The MQTT broker container stays running for the next start (or remove it with
`local/cleanup-local.sh`).

On first run, `setup-local.sh` may ask for your Ubuntu password so it can
install missing packages (`curl`, Docker, `python3.12`/`python3.12-venv` from
the deadsnakes PPA on Ubuntu when 3.11–3.13 is missing). The script adds your
user to the `docker` group and uses `sudo docker` during that first run if the
group is not active yet. Log out and back in once if you want plain `docker` to
work without `sudo` afterwards.

Setup is safe to run again: finished steps and checksum-correct downloads are
skipped. Pass `--skip-models` or `--skip-runner` to skip the large downloads.

## What gets installed, and where

| Item | Location |
|---|---|
| Python venv and Linux packages | `local/vision/.venv` |
| RF-DETR, CLIP, YuNet/SFace face, OWLv2, MiniCPM-V models | `local/vision/models` |
| llama.cpp runner for MiniCPM-V (GPU only) | `local/vision/runner` |
| Alert engine binary | `~/arivien-run/target/release/arivien-engine` |
| Generated engine config and database | `~/arivien-run/arivien.local.yml`, `~/arivien-run/data/vision.db` |
| Mosquitto config | `~/arivien-run/mosquitto.conf` |
| Broker container | Docker container `arivien-local-mosquitto` on `127.0.0.1:1883` |
| Live screen data (cameras, settings, alerts, recordings, logs) | `local/vision/` |

The live screen is started with `--home local/vision`, so models and app data
stay inside this repository folder instead of the older Windows path
`~/arivien-webcam`. The legacy path is still checked and cleaned up by
`local/cleanup-local.sh`.

## Missing commands added for the cast files

The casts showed what was missing or wrong in the manual walkthrough. These are
now handled by the scripts or fixed in code:

| Cast problem | What now covers it |
|---|---|
| `vision1.cast`: Ubuntu had Python 3.14, the script stopped, and `python3.12` was installed manually from deadsnakes | `setup-local.sh` finds Python 3.11–3.13 or installs `python3.12` + `python3.12-venv` on Ubuntu |
| `vision1.cast`: `newgrp docker` was not found | setup no longer calls `newgrp`; it updates the `docker` group and falls back to `sudo docker` for that run |
| `vision1.cast`: `./local/setup-local.sh` was not found because it was run from `~` / copied from `~/Downloads` | run it from the repo path; the script locates the repo itself |
| `vision1.cast`: small models were downloaded by hand into `~/arivien-webcam/models`, and face/seek models were missed | setup downloads all models with SHA-256 checks into `local/vision/models` |
| `vision1.cast`: `./start.sh` did not exist | added `local/start-local.sh` and `local/vision/start.sh` |
| `vision1.cast` / `vision3.cast`: `llama-server.exe` was assumed and MiniCPM crashed | `brain.py` accepts `llama-server` on Linux and treats MiniCPM as optional |
| `vision2.cast`: `arivien-engine -c ...` failed (`unexpected argument '-c'`) | `start-local.sh` uses the correct `--config`, `--host` and `--port` flags |
| `vision2.cast`: broker was started separately and the engine ran in the foreground | `start-local.sh` starts/creates the broker, starts the engine in the background with a log, waits for `/healthz`, then runs the screen |
| `vision2.cast`: no cleanup commands | added `local/cleanup-local.sh` and [the cleanup guide](local-cleanup.md) |
| `vision3.cast`: `CAP_DSHOW` on Linux made the webcam fail | `app.py` uses `CAP_V4L2` on Linux and `CAP_DSHOW` on Windows |
| `vision3.cast`: `'MiniCPM' object has no attribute 'url'` when the runner was absent | `brain.py` initialises the fallback fields safely and disables descriptions without breaking alerts |
| `vision3.cast`: huge recursive `vision3.cast` was copied into another project | cleanup can remove cast recordings with `--casts` |

## Useful commands

Check the engine config without starting it:

```bash
~/arivien-run/target/release/arivien-engine --config ~/arivien-run/arivien.local.yml --check
```

Check that the services are up:

```bash
curl -fsS http://127.0.0.1:8080/healthz
curl -fsS http://127.0.0.1:8090/api/state | head -c 300
docker ps --filter name=arivien-local-mosquitto
```

Start in the background manually (equivalent to what `start-local.sh` does):

```bash
docker start arivien-local-mosquitto
~/arivien-run/target/release/arivien-engine \
  --config ~/arivien-run/arivien.local.yml \
  --host 127.0.0.1 --port 8080 > ~/arivien-run/engine.log 2>&1 &
cd ~/arivien-vision/local/vision
./start.sh            # or: ./.venv/bin/python app.py --home . --cpu
```

Stop everything without deleting anything:

```bash
pkill -f "local/vision/app.py" || true
pkill -f "arivien-engine --config" || true
docker stop arivien-local-mosquitto
```

## Troubleshooting

- **"Python 3.11, 3.12 or 3.13 is needed"**: install `python3.12` and
  `python3.12-venv` (Ubuntu: `sudo add-apt-repository -y ppa:deadsnakes/ppa &&
  sudo apt update && sudo apt install -y python3.12 python3.12-venv`), then run
  `./local/setup-local.sh` again.
- **Docker permission denied**: log out and back in after setup added you to the
  `docker` group, or run the command with `sudo docker`.
- **Port 8080 already in use / login prompt on the engine**: the Docker Compose
  engine is running. Stop it with `docker compose stop arivien` (or
  `docker compose stop arivien mosquitto`).
- **Checksum failed while downloading**: the bad partial file is deleted by the
  script; run `./local/setup-local.sh` again. Leftover `*.part` files can be
  removed with `./local/cleanup-local.sh`.
- **Webcam unavailable (C5)**: close other programs using the camera and check
  `ls -l /dev/video*`. On Linux the app opens it with `CAP_V4L2`.
- **GPU not used / very slow**: check `nvidia-smi`; setup only installs the
  CUDA llama.cpp runner when an NVIDIA GPU is detected, and the ONNX packages
  may run on CPU. Use `--cpu` to make CPU mode explicit.
- **MiniCPM-V descriptions are off**: alerts still work with RF-DETR. Install
  the runner and `models/minicpm/eyes.gguf` with `./local/setup-local.sh`
  (needs an NVIDIA GPU for the current CUDA archive).
- **Cast files take a lot of disk space**: `vision3.cast` can be very large
  because a recursive `grep` recorded its own output; remove recordings with
  `./local/cleanup-local.sh --casts` or delete them manually.

For removing the setup, see [local-cleanup.md](local-cleanup.md).
