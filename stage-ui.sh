#!/bin/bash
# Builds the LinuxCNC_UI frontend natively on the x86 build host (the CB1's 1 GB RAM
# can't run `vite build`) and stages the repo for the image.
#   stage-ui.sh <output dir>
# The frontend dist is plain HTML/JS/CSS, so building it on x86 is fine for arm64.
set -euo pipefail

OUT="$1"
UI_REMOTE="${UI_REMOTE:-https://github.com/q4yz/LinuxCNC_UI}"
# A local checkout (the author's Windows repo, seen from WSL) if there is one, else GitHub
UI_LOCAL="${UI_LOCAL:-/mnt/c/Users/pc/IdeaProjects/LinuxCNC_UI}"
if [[ -z "${UI_REPO:-}" ]]; then
	if [[ -d "$UI_LOCAL/.git" ]]; then UI_REPO="$UI_LOCAL"; else UI_REPO="$UI_REMOTE"; fi
fi
# Default branch: what the local checkout has checked out, main for GitHub
if [[ -z "${UI_BRANCH:-}" ]]; then
	if [[ -d "$UI_REPO/.git" ]]; then
		UI_BRANCH="$(git -c safe.directory='*' -C "$UI_REPO" symbolic-ref --short HEAD)"
	else
		UI_BRANCH=main
	fi
fi
NODE_VERSION="${NODE_VERSION:-v22.20.0}"
WORK=/root/linuxcnc-ui-stage

apt-get install -y -qq python3-venv python3-pip xz-utils rsync > /dev/null

# Ubuntu's own nodejs is too old for Vite 7
if [[ "$(/opt/node/bin/node --version 2>/dev/null)" != "$NODE_VERSION" ]]; then
	rm -rf /opt/node
	curl -fsSL "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-x64.tar.xz" | tar -xJ -C /opt
	mv "/opt/node-${NODE_VERSION}-linux-x64" /opt/node
fi
export PATH=/opt/node/bin:$PATH

# Committed state of the branch only, so `git pull` updates on the CB1 stay clean
rm -rf "$WORK"
if [[ -d "$UI_REPO/.git" ]]; then
	# A Windows checkout isn't owned by root, so git's upload-pack needs the safe.directory override too
	git clone --upload-pack="git -c safe.directory='*' upload-pack" --branch "$UI_BRANCH" "file://$UI_REPO" "$WORK"
else
	git clone --branch "$UI_BRANCH" "$UI_REPO" "$WORK"
fi
git -C "$WORK" remote set-url origin "$UI_REMOTE"

# OpenAPI schemas without starting any backend (same as rebuild_ui.sh)
python3 -m venv "$WORK/.build-venv"
"$WORK/.build-venv/bin/pip" install -q -r "$WORK/backend/requirements-machine.txt" -r "$WORK/backend/requirements-system.txt"
SCHEMA_DIR="$(mktemp -d)"
"$WORK/.build-venv/bin/python" "$WORK/backend/dump_openapi.py" machine "$SCHEMA_DIR/machine.json"
"$WORK/.build-venv/bin/python" "$WORK/backend/dump_openapi.py" system "$SCHEMA_DIR/system.json"

cd "$WORK/frontend"
export OPENAPI_FILE="$SCHEMA_DIR/machine.json" OPENAPI_FILE_SYSTEM="$SCHEMA_DIR/system.json"
# `npm install` like install.sh/rebuild_ui.sh: the committed lock file isn't always in sync for `npm ci`
npm install --no-audit --no-fund
npm run generate-api
npm run build

# npm install rewrites the lock file; keep the checkout clean so `git pull` works on the CB1
git -C "$WORK" checkout -- frontend/package-lock.json

# node_modules holds x86 binaries and is useless on arm64; the venv is rebuilt in the image
rm -rf "$WORK/frontend/node_modules" "$WORK/.build-venv" "$SCHEMA_DIR"

mkdir -p "$OUT"
rsync -a --delete "$WORK/" "$OUT/"
echo "Staged LinuxCNC_UI $(git -C "$WORK" rev-parse --short HEAD) ($UI_BRANCH) -> $OUT"
