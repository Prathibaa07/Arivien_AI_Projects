import os
from collections import defaultdict

stats = defaultdict(lambda: {"files": 0, "lines": 0, "bytes": 0})
skip_dirs = {".git", "node_modules", "__pycache__", ".pnpm-store", "dist"}

for root, dirs, files in os.walk("."):
    dirs[:] = [d for d in dirs if d not in skip_dirs]
    for name in files:
        path = os.path.join(root, name)
        ext = os.path.splitext(name)[1].lower() or "(no ext)"
        try:
            size = os.path.getsize(path)
            with open(path, "r", encoding="utf-8", errors="ignore") as f:
                lines = sum(1 for _ in f)
        except OSError:
            continue
        stats[ext]["files"] += 1
        stats[ext]["lines"] += lines
        stats[ext]["bytes"] += size

print(f"{'Extension':<12} {'Files':>8} {'Lines':>12} {'Size (KB)':>12}")
print("-" * 46)
for ext, s in sorted(stats.items(), key=lambda x: x[1]["lines"], reverse=True):
    print(f"{ext:<12} {s['files']:>8} {s['lines']:>12} {s['bytes']/1024:>12.2f}")
