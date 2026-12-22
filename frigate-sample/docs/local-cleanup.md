# Local cleanup

Use `local/cleanup-local.sh` to stop and remove the native Linux setup created by
`local/setup-local.sh` (see [local-setup.md](local-setup.md)). It is safe to
run again and does not need Docker to be running.

## Quick use

```bash
cd ~/arivien-vision
./local/cleanup-local.sh              # uninstall programs/models, keep user data
./local/cleanup-local.sh --dry-run    # print what would be removed
./local/cleanup-local.sh --purge      # also delete cameras, alerts, people, recordings
./local/cleanup-local.sh --all        # full uninstall: purge + casts + Docker images
```

Useful options:

| Option | Effect |
|---|---|
| `--purge` | Also delete user data in `local/vision` and `~/arivien-webcam` (cameras, settings, alerts, people, snapshots, recordings) |
| `--keep-models` | Keep `local/vision/models` so the next setup only reinstalls code |
| `--casts` | Also delete `~/vision1.cast`, `./vision2.cast` and `local/vision/vision3.cast` |
| `--images` | Also remove the unused `arivien/engine:0.3.0` and `eclipse-mosquitto:2` Docker images |
| `--all` | Same as `--purge --casts --images` |
| `--dry-run` | Only print actions |
| `-h`, `--help` | Show usage |

## What the default cleanup removes

- Local processes: `local/vision/app.py` and the local `arivien-engine`
- Docker container `arivien-local-mosquitto`
- `~/arivien-run` (engine binary, config, engine database, logs)
- `local/vision/.venv`, `local/vision/runner`, `local/vision/__pycache__`
- `local/vision/models` (unless `--keep-models`), including `.part` downloads
- `local/vision/minicpm.log` and `/tmp/arivien-engine.log`
- Older leftover installs in `~/arivien-webcam/models`, `runner`, `venv2`,
  `minicpm.log` and `logs`

## What is kept by default

Your data in `local/vision` is kept unless `--purge` is given:

- `cameras.json`, `settings.json`, `phone.json`
- `alerts.db`, `entries.db`, `memory.db`, `people.db`, `doors.db`, `clips.db`
- `snapshots/`, `sightings/`, `recordings/`, `logs/`
- The cast recordings `vision1.cast`, `vision2.cast`, `vision3.cast` (use `--casts`)

## Manual equivalents

Stop the two local processes:

```bash
pkill -f "local/vision/app.py" || true
pkill -f "arivien-engine --config" || true
```

Remove the broker container:

```bash
docker rm -f arivien-local-mosquitto
```

Remove installed files by hand:

```bash
rm -rf ~/arivien-run
rm -rf local/vision/.venv local/vision/runner local/vision/models local/vision/__pycache__
rm -f local/vision/minicpm.log /tmp/arivien-engine.log
```

Remove old cast recordings (optional; `vision3.cast` may be hundreds of MB):

```bash
rm -f ~/vision1.cast vision2.cast local/vision/vision3.cast
```

If you want to reclaim Docker and apt space after a full uninstall, the
commands from `vision1.cast` are:

```bash
docker image rm arivien/engine:0.3.0 eclipse-mosquitto:2   # only if unused
sudo apt autoremove -y && sudo apt clean
docker system prune -f                                     # warning: affects all Docker projects
```

The cleanup script deliberately does **not** run `docker system prune` or
uninstall system packages (Docker, Python, apt packages) automatically because
other projects on the computer may use them. Remove packages yourself only if
you are sure:

```bash
sudo apt remove docker.io python3.12 python3.12-venv
```

## After cleanup

Run `./local/setup-local.sh` to set everything up again, then
`./local/start-local.sh` (or `--cpu`). If Docker group permissions were reset or
you changed systems, see [local-setup.md](local-setup.md#troubleshooting).
