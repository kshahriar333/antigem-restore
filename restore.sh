#!/usr/bin/env bash
# AntiGem + FreeLLMAPI one-command restore (after phone reset).
#
# Usage (paste in the AntiGem terminal right after installing AntiGem):
#   bash <(curl -fsSL https://raw.githubusercontent.com/kshahriar333/antigem-restore/main/restore.sh)
#
# What it does, automatically:
#   1. Logs in to GitHub if needed (one browser authorize tap)
#   2. Downloads the latest daily backup release from the PRIVATE
#      kshahriar333/antigem-backup repo
#   3. Extracts it, clones the freellmapi repo from the bundle, then
#      overlays freellmapi-working-tree.tar.gz (modified + untracked
#      files that were never committed at backup time)
#   4. Restores DB + encryption key, custom commands, memory, and the
#      home/ config mirror (Codex, Claude Code, Antigravity, OpenCode,
#      gh, skills, plugins manifests)
#   5. npm install + starts the server watchdog
#
# Options:
#   --dry-run     download + show the plan, change nothing
#   FORCE=1       run even if a freellmapi setup already exists
#
# The backup itself contains secrets and lives only in the private repo.
# This script contains no secrets.
set -u

BACKUP_REPO="kshahriar333/antigem-backup"
WORK="$HOME/restore-work"
DL="$WORK/download"
PKG="$WORK/package"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

log() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

command -v git >/dev/null 2>&1 || die "git pawa jay nai — AntiGem terminal thekei run koro, git thakar kotha."
command -v gh >/dev/null 2>&1 || die "gh (GitHub CLI) pawa jay nai — ei environment-e restore script cholbe na."

if [ -f "$HOME/freellmapi/server/data/freeapi.db" ] && [ "${FORCE:-}" != "1" ] && [ "$DRY" != "1" ]; then
  die "Mone hocche setup already ache (\$HOME/freellmapi/server/data/freeapi.db). Nischit na hole --dry-run diye dekho."
fi

mkdir -p "$DL" "$PKG"

# --- 1. GitHub login (gh respects GH_TOKEN env if set) -------------------
if ! gh auth status >/dev/null 2>&1; then
  log "GitHub login lagbe — browser khulbe, ekbar Authorize tap koro"
  gh auth login --hostname github.com --git-protocol https --web || die "GitHub login complete hoynai."
fi
log "GitHub login OK"

# --- 2. Latest daily backup download -------------------------------------
log "Latest backup download hocche ($BACKUP_REPO)..."
gh release download --repo "$BACKUP_REPO" --pattern 'antigem-backup-*.tar.gz' \
  --dir "$DL" --clobber || die "Backup download hoy nai. GitHub login thik ache kina dekho."
TARBALL="$(ls -t "$DL"/antigem-backup-*.tar.gz 2>/dev/null | head -n1)"
[ -n "$TARBALL" ] || die "Downloaded tarball pawa jay nai."
log "Downloaded: $TARBALL"

# --- 3. Extract -----------------------------------------------------------
log "Extract hocche..."
tar -xzf "$TARBALL" -C "$PKG" || die "Extract fail hoise."
[ -f "$PKG/freellmapi.bundle" ] || die "Package-e freellmapi.bundle nai — backup corrupt?"
[ -f "$PKG/RECOVERY.md" ] && log "Full guide: $PKG/RECOVERY.md (ar repo-r root-eo thakbe)"

if [ "$DRY" = "1" ]; then
  log "DRY-RUN — niche ja ja hoto (ekhon kichui change kori nai):"
  echo "  git clone $PKG/freellmapi.bundle \$HOME/freellmapi"
  echo "  tar -xzf freellmapi-working-tree.tar.gz (thakle) clone-er upor overlay"
  echo "  cp freeapi.db + .encryption-key -> freellmapi/server/data/"
  echo "  cp opencode-commands -> ~/.config/opencode/commands/"
  echo "  cp antigem-memory -> ~/.antigem/memory/"
  echo "  cp -r home/. -> \$HOME/   (Codex/Claude/Antigravity/OpenCode config + login)"
  echo "  cp opencode.db -> ~/.local/share/opencode/ (app bondho thakle)"
  echo "  npm install; bash scripts/keep-dev-running.sh &"
  exit 0
fi

# --- 4. Clone repo ---------------------------------------------------------
if [ -d "$HOME/freellmapi" ]; then
  mv "$HOME/freellmapi" "$HOME/freellmapi.old-$(date +%Y%m%d%H%M%S)"
  log "Purono freellmapi folder rename kore rakha hoise (.old timestamp)"
fi
git clone -q "$PKG/freellmapi.bundle" "$HOME/freellmapi" || die "Git clone fail hoise."
log "Repo clone done"

# 4b. Working-tree overlay: backup-time er uncommitted + untracked file
#     gulo (bundle-e thake na). Thakle clone-er upor extract koro.
if [ -f "$PKG/freellmapi-working-tree.tar.gz" ]; then
  tar -xzf "$PKG/freellmapi-working-tree.tar.gz" -C "$HOME/freellmapi" || die "Working tree extract fail hoise."
  log "Working tree restored (uncommitted + untracked file shoho)"
fi

# --- 5. DB + encryption key (duita ekshathe) --------------------------------
mkdir -p "$HOME/freellmapi/server/data"
cp "$PKG/freeapi.db" "$HOME/freellmapi/server/data/freeapi.db"
cp "$PKG/.encryption-key" "$HOME/freellmapi/server/data/.encryption-key"
log "DB + encryption key restored"

# --- 6. Commands + memory + home config mirror -----------------------------
mkdir -p "$HOME/.config/opencode/commands" "$HOME/.antigem/memory"
[ -d "$PKG/opencode-commands" ] && cp -r "$PKG/opencode-commands/." "$HOME/.config/opencode/commands/"
[ -d "$PKG/antigem-memory" ] && cp -r "$PKG/antigem-memory/." "$HOME/.antigem/memory/"
[ -d "$PKG/home" ] && cp -r "$PKG/home/." "$HOME/"
log "Commands, memory, Codex/Claude/Antigravity/OpenCode configs restored"

# --- 7. OpenCode DB (automations + provider connections) -------------------
# Live DB replace kora risky jodi app cholche; busy hole pending file rakhi.
mkdir -p "$HOME/.local/share/opencode"
DEST_DB="$HOME/.local/share/opencode/opencode.db"
# Newer backups carry opencode.db only inside the home mirror.
SRC_DB="$PKG/opencode.db"
[ -f "$SRC_DB" ] || SRC_DB="$PKG/home/.local/share/opencode/opencode.db"
if [ ! -f "$SRC_DB" ]; then
  log "WARN: backup-e opencode.db pawa jay nai — automations abar banate hobe (antigem-automations.json dekho)"
elif command -v fuser >/dev/null 2>&1 && fuser "$DEST_DB" >/dev/null 2>&1; then
  cp "$SRC_DB" "$DEST_DB.pending"
  log "APP CHOLCHE — opencode.db swap deferred. AntiGem bondho kore ei command ta dio:"
  echo "  mv $DEST_DB.pending $DEST_DB"
else
  cp "$SRC_DB" "$DEST_DB"
  log "OpenCode DB restored (automations + connections)"
fi

# --- 8. Install + start ------------------------------------------------------
log "npm install hocche (koyek minute lagte pare)..."
(cd "$HOME/freellmapi" && npm install --silent) || die "npm install fail — node/npm ache kina dekho."

log "Server watchdog start hocche..."
nohup bash "$HOME/freellmapi/scripts/keep-dev-running.sh" >"$HOME/backups-watchdog.log" 2>&1 &
sleep 5
curl -fsS http://127.0.0.1:3001/ >/dev/null 2>&1 && echo "API 3001 OK" || echo "API 3001 ekhono asche na — koyek second wait kore abar dekho"
curl -fsS http://127.0.0.1:5173/ >/dev/null 2>&1 && echo "Dashboard 5173 OK" || echo "Dashboard 5173 ekhono asche na"

cat <<'EOF'

==> Restore pray sesh! EKHON TUMI KORO:
  1. AntiGem app-close kore abar kholo (jodi opencode.db pending thake, uporer mv command ta age dio)
  2. Model picker -> search "auto" -> "Auto (router picks the best available model)" select koro
  3. Chat-e /status likhe test koro
  4. Phone settings: AntiGem notification ON + battery unrestricted
EOF
