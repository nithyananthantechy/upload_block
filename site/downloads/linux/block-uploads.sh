#!/usr/bin/env bash
#
# NitechSpark Upload Block - Linux endpoint deployment
#
# Removes the ability to upload files from a Linux workstation:
#   * Chromium-family browsers (Chrome, Chromium, Edge, Brave) lose the file picker
#     and get a URL blocklist for cloud storage, webmail, paste and remote-access sites.
#   * Firefox gets the same through /etc/firefox/policies/policies.json.
#   * USB mass storage is deauthorised (keyboards, mice and headsets keep working).
#
# Every file it creates or edits is backed up first, so --rollback restores the
# exact previous state. Run --dry-run to see the plan without touching anything.
#
# Usage:
#   sudo ./block-uploads.sh --dry-run
#   sudo ./block-uploads.sh
#   sudo ./block-uploads.sh --status          # no root needed
#   sudo ./block-uploads.sh --rollback
#
# Options:
#   --dry-run              Print what would change, write nothing.
#   --status               Read-only PASS/FAIL report.
#   --rollback             Restore every file from the backup manifest.
#   --allow HOST[,HOST]    Keep these hosts reachable (repeatable).
#   --block-chat           Also block web chat / AI tools that accept uploads.
#   --skip-usb             Do not touch USB storage.
#   --skip-firefox         Do not touch Firefox policies.
#   --hosts-file PATH      Read extra blocklist hosts from PATH.
#   --no-reload            Do not reload udev after writing rules.
#   -h, --help             Show this help.
#
# Version 1.1.0

set -euo pipefail

VERSION="1.1.0"
PROGRAM="$(basename -- "$0")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

STATE_DIR="/var/lib/nitechspark-upload-block"
BACKUP_DIR="$STATE_DIR/backup"
MANIFEST="$STATE_DIR/manifest.tsv"
LOG_DIR="/var/log/nitechspark-upload-block"

MODE="apply"
DRY_RUN=0
SKIP_USB=0
SKIP_FIREFOX=0
BLOCK_CHAT=0
RELOAD_UDEV=1
HOSTS_FILE=""
ALLOWED_HOSTS=()

CHROMIUM_DIRS=(
    "/etc/opt/chrome/policies/managed"
    "/etc/chromium/policies/managed"
    "/etc/opt/edge/policies/managed"
    "/etc/brave/policies/managed"
)

FIREFOX_POLICY_FILE="/etc/firefox/policies/policies.json"
MODPROBE_FILE="/etc/modprobe.d/nitechspark-usb-storage.conf"
UDEV_FILE="/etc/udev/rules.d/99-nitechspark-usb-storage.rules"

# ---------------------------------------------------------------------------
# Default blocklist (kept identical to shared/blocked-hosts.txt)
# ---------------------------------------------------------------------------
read -r -d '' DEFAULT_HOSTS <<'HOSTS' || true
dropbox.com
dropboxusercontent.com
drive.google.com
docs.google.com
onedrive.live.com
1drv.ms
sharepoint.com
box.com
mega.nz
mega.io
pcloud.com
icedrive.net
sync.com
tresorit.com
koofr.net
mediafire.com
4shared.com
sendspace.com
filedropper.com
file.io
transfer.sh
gofile.io
pixeldrain.com
catbox.moe
bayfiles.com
krakenfiles.com
zippyshare.com
workupload.com
filetransfer.io
swisstransfer.com
filemail.com
send-anywhere.com
wormhole.app
easyupload.io
filebin.net
wetransfer.com
we.tl
litterbox.catbox.moe
gmail.com
mail.google.com
outlook.com
outlook.live.com
hotmail.com
mail.yahoo.com
mail.proton.me
protonmail.com
tutanota.com
tutamail.com
mail.zoho.com
mail.yandex.com
mail.ru
gmx.com
gmx.net
mail.com
aol.com
icloud.com
me.com
fastmail.com
hushmail.com
pastebin.com
paste.ee
hastebin.com
ghostbin.com
remotedesktop.google.com
anydesk.com
teamviewer.com
splashtop.com
rustdesk.com
HOSTS

CHAT_HOSTS="chatgpt.com
chat.openai.com
claude.ai
gemini.google.com
copilot.microsoft.com
web.whatsapp.com
web.telegram.org
discord.com
slack.com
teams.microsoft.com
zoom.us"

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_GREEN=$'\033[32m'; C_RED=$'\033[31m'; C_YELLOW=$'\033[33m'
    C_DIM=$'\033[2m'; C_CYAN=$'\033[36m'; C_RESET=$'\033[0m'
else
    C_GREEN=""; C_RED=""; C_YELLOW=""; C_DIM=""; C_CYAN=""; C_RESET=""
fi

say()  { printf '%s\n' "$*"; }
info() { printf '%s\n' "$*"; }
ok()   { printf '%s[PASS]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
bad()  { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_RESET" "$*"; }
dim()  { printf '%s%s%s\n' "$C_DIM" "$*" "$C_RESET"; }

die() { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }

usage() {
    cat <<'USAGE'
NitechSpark Upload Block - Linux endpoint deployment

Usage:
  sudo ./block-uploads.sh --dry-run
  sudo ./block-uploads.sh
  sudo ./block-uploads.sh --status
  sudo ./block-uploads.sh --rollback

Options:
  --dry-run              Print what would change, write nothing.
  --status               Read-only PASS/FAIL report (no root needed).
  --rollback             Restore every file from the backup manifest.
  --allow HOST[,HOST]    Keep these hosts reachable (repeatable).
  --block-chat           Also block web chat / AI tools that accept uploads.
  --skip-usb             Do not touch USB storage.
  --skip-firefox         Do not touch Firefox policies.
  --hosts-file PATH      Read extra blocklist hosts from PATH.
  --no-reload            Do not reload udev after writing rules.
  -h, --help             Show this help.

Reads shared/blocked-hosts.txt when the kit folder is intact; otherwise the
embedded list is used, so the script also works as a single file.
USAGE
    exit 0
}

need_root() {
    if [ "$(id -u)" -ne 0 ]; then
        die "This action writes system policy files. Re-run with sudo."
    fi
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
add_allowed() {
    local raw="$1" item
    IFS=',' read -r -a items <<< "$raw"
    for item in "${items[@]}"; do
        item="$(printf '%s' "$item" | tr '[:upper:]' '[:lower:]' \
            | sed -E 's#^[a-z]+://##; s#/.*$##; s#:[0-9]+$##; s#\.$##')"
        [ -n "$item" ] && ALLOWED_HOSTS+=("$item")
    done
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run)      DRY_RUN=1 ;;
        --status)       MODE="status" ;;
        --rollback)     MODE="rollback" ;;
        --block-chat)   BLOCK_CHAT=1 ;;
        --skip-usb)     SKIP_USB=1 ;;
        --skip-firefox) SKIP_FIREFOX=1 ;;
        --no-reload)    RELOAD_UDEV=0 ;;
        --allow)        [ "$#" -ge 2 ] || die "--allow needs a value"; add_allowed "$2"; shift ;;
        --allow=*)      add_allowed "${1#*=}" ;;
        --hosts-file)   [ "$#" -ge 2 ] || die "--hosts-file needs a path"; HOSTS_FILE="$2"; shift ;;
        --hosts-file=*) HOSTS_FILE="${1#*=}" ;;
        -h|--help)      usage ;;
        *)              die "Unknown option: $1 (try --help)" ;;
    esac
    shift
done

# ---------------------------------------------------------------------------
# Backup journal
# ---------------------------------------------------------------------------
manifest_has() {
    [ -f "$MANIFEST" ] || return 1
    cut -f1 "$MANIFEST" | grep -Fxq -- "$1"
}

stage_file() {
    local path="$1" name mode
    manifest_has "$path" && return 0
    if [ -e "$path" ]; then
        name="$(printf '%s' "${path#/}" | sed 's#/#__#g')"
        mode="$(stat -c '%a' "$path")"
        cp -a -- "$path" "$BACKUP_DIR/$name"
        printf '%s\tpresent\t%s\t%s\n' "$path" "$name" "$mode" >> "$MANIFEST"
    else
        printf '%s\tabsent\t\t\n' "$path" >> "$MANIFEST"
    fi
}

stage_dir() {
    local dir="$1"
    manifest_has "$dir" && return 0
    [ -d "$dir" ] && return 0
    printf '%s\tdir\t\t\n' "$dir" >> "$MANIFEST"
}

init_state() {
    mkdir -p -- "$STATE_DIR" "$BACKUP_DIR" "$LOG_DIR"
    [ -f "$MANIFEST" ] || : > "$MANIFEST"
    chmod 0700 "$STATE_DIR" 2>/dev/null || true
}

install_content() {
    local path="$1" content="$2" tmp
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s write %s (%s bytes)\n' \
            "$C_DIM" "$C_RESET" "$path" "${#content}"
        return 0
    fi
    stage_dir "$(dirname -- "$path")"
    stage_file "$path"
    mkdir -p -- "$(dirname -- "$path")"
    tmp="$path.nitechspark.$$"
    printf '%s\n' "$content" > "$tmp"
    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$path"
    printf '  wrote %s\n' "$path"
}

# ---------------------------------------------------------------------------
# Host list
# ---------------------------------------------------------------------------
host_allowed() {
    local host="$1" allow
    for allow in ${ALLOWED_HOSTS[@]+"${ALLOWED_HOSTS[@]}"}; do
        if [ "$host" = "$allow" ] || [[ "$host" == *".$allow" ]]; then
            return 0
        fi
    done
    return 1
}

build_blocklist() {
    local raw=() line

    while IFS= read -r line; do raw+=("$line"); done <<< "$DEFAULT_HOSTS"
    if [ -f "$SCRIPT_DIR/../shared/blocked-hosts.txt" ]; then
        while IFS= read -r line; do raw+=("$line"); done < "$SCRIPT_DIR/../shared/blocked-hosts.txt"
    fi
    if [ -n "$HOSTS_FILE" ]; then
        [ -f "$HOSTS_FILE" ] || die "Hosts file not found: $HOSTS_FILE"
        while IFS= read -r line; do raw+=("$line"); done < "$HOSTS_FILE"
    fi
    if [ "$BLOCK_CHAT" -eq 1 ]; then
        while IFS= read -r line; do raw+=("$line"); done <<< "$CHAT_HOSTS"
    fi

    local line host
    BLOCKED=()
    for line in "${raw[@]}"; do
        line="${line%%#*}"
        host="$(printf '%s' "$line" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]' | sed 's#\.$##')"
        [ -z "$host" ] && continue
        [[ "$host" =~ ^[a-z0-9.-]+$ ]] || continue
        host_allowed "$host" && continue
        BLOCKED+=("$host")
    done

    # de-duplicate, keep order
    local -A seen=()
    local unique=()
    for host in ${BLOCKED[@]+"${BLOCKED[@]}"}; do
        [ -n "${seen[$host]:-}" ] && continue
        seen[$host]=1
        unique+=("$host")
    done
    BLOCKED=(${unique[@]+"${unique[@]}"})
}

# ---------------------------------------------------------------------------
# Content builders
# ---------------------------------------------------------------------------
build_chromium_json() {
    local first=1 host pattern
    printf '{\n'
    printf '  "AllowFileSelectionDialogs": false,\n'
    printf '  "DnsOverHttpsMode": "off",\n'
    printf '  "URLBlocklist": [\n'
    for host in ${BLOCKED[@]+"${BLOCKED[@]}"}; do
        for pattern in "*://$host/*" "*://*.$host/*"; do
            if [ "$first" -eq 1 ]; then first=0; else printf ',\n'; fi
            printf '    "%s"' "$pattern"
        done
    done
    printf '\n  ]\n}\n'
}

build_udev_rule() {
    cat <<'RULE'
# NitechSpark Upload Block - deauthorise USB mass-storage interfaces.
# HID (keyboards, mice, headsets) and non-storage devices are unaffected.
ACTION=="add", SUBSYSTEMS=="usb", ATTRS{bInterfaceClass}=="08", ATTRS{bInterfaceSubClass}=="06", ATTRS{bInterfaceProtocol}=="50", RUN+="/bin/sh -c 'echo 0 > /sys$DEVPATH/authorized'"
RULE
}

build_modprobe_conf() {
    cat <<'CONF'
# NitechSpark Upload Block - refuse to load the USB mass-storage driver.
# Remove this file and reload the module (or reboot) to re-enable USB drives.
blacklist usb-storage
install usb-storage /bin/false
CONF
}

# ---------------------------------------------------------------------------
# Firefox: merge into policies.json (never clobber an existing org policy)
# ---------------------------------------------------------------------------
merge_firefox_policy() {
    local path="$1" merge_hosts
    merge_hosts="$(printf '%s\n' ${BLOCKED[@]+"${BLOCKED[@]}"})"

    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s merge Firefox policy into %s (%s hosts)\n' \
            "$C_DIM" "$C_RESET" "$path" "${#BLOCKED[@]}"
        return 0
    fi

    stage_dir "$(dirname -- "$path")"
    stage_file "$path"

    if command -v python3 >/dev/null 2>&1; then
        FF_FILE="$path" FF_BLOCK="$merge_hosts" python3 - <<'PY'
import json
import os

path = os.environ["FF_FILE"]
hosts = [line.strip() for line in os.environ["FF_BLOCK"].splitlines() if line.strip()]

os.makedirs(os.path.dirname(path), exist_ok=True)

data = {}
if os.path.exists(path) and os.path.getsize(path) > 0:
    try:
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except ValueError:
        raise SystemExit("existing policies.json is not valid JSON - fix or remove it first")
if not isinstance(data, dict):
    raise SystemExit("existing policies.json is not a JSON object")

policies = data.setdefault("policies", {})
policies["AllowFileSelectionDialogs"] = False
policies["DNSOverHTTPS"] = {"Enabled": False}
policies["DisableDeveloperTools"] = True

website_filter = policies.setdefault("WebsiteFilter", {})
block = website_filter.get("Block") or []
for host in hosts:
    pattern = "*://*.{}/*".format(host)
    if pattern not in block:
        block.append(pattern)
website_filter["Block"] = block
website_filter.setdefault("Exceptions", [])

tmp = path + ".nitechspark.tmp"
with open(tmp, "w", encoding="utf-8") as handle:
    json.dump(data, handle, indent=2)
    handle.write("\n")
os.replace(tmp, path)
PY
        printf '  merged %s\n' "$path"
        return 0
    fi

    if command -v jq >/dev/null 2>&1; then
        local tmp="$path.nitechspark.tmp" filter
        filter='.policies = ((.policies // {}) + {AllowFileSelectionDialogs: false, DNSOverHTTPS: {Enabled: false}, DisableDeveloperTools: true}) | .policies.WebsiteFilter = ((.policies.WebsiteFilter // {}) + {Exceptions: ((.policies.WebsiteFilter.Exceptions // []))}) | .policies.WebsiteFilter.Block = (((.policies.WebsiteFilter.Block // []) + $new[0]) | unique)'
        printf '%s\n' ${BLOCKED[@]+"${BLOCKED[@]}"} \
            | jq -R -s 'split("\n") | map(select(length > 0) | "*://*." + . + "/*")' > "$tmp.patterns"
        if [ -s "$path" ]; then
            jq --slurpfile new "$tmp.patterns" "$filter" "$path" > "$tmp"
        else
            jq -n --slurpfile new "$tmp.patterns"\
                '{policies: {AllowFileSelectionDialogs: false, DNSOverHTTPS: {Enabled: false}, DisableDeveloperTools: true, WebsiteFilter: {Block: $new[0], Exceptions: []}}}' > "$tmp"
        fi
        mv -f -- "$tmp" "$path"
        rm -f -- "$tmp.patterns"
        printf '  merged %s (jq)\n' "$path"
        return 0
    fi

    warn "Neither python3 nor jq is installed - Firefox policy was not written."
    warn "Install python3 (recommended) or merge $path by hand."
    return 1
}

# ---------------------------------------------------------------------------
# Apply
# ---------------------------------------------------------------------------
detect_browsers() {
    local found=()
    { command -v google-chrome >/dev/null 2>&1 || [ -d /opt/google/chrome ]; } && found+=("Chrome")
    { command -v chromium >/dev/null 2>&1 || command -v chromium-browser >/dev/null 2>&1 || [ -d /usr/lib/chromium ]; } && found+=("Chromium")
    { command -v microsoft-edge >/dev/null 2>&1 || [ -d /opt/microsoft/msedge ]; } && found+=("Edge")
    { command -v brave-browser >/dev/null 2>&1 || [ -d /opt/brave.com ]; } && found+=("Brave")
    { [ -d /usr/lib/firefox ] || [ -d /usr/lib64/firefox ] || [ -d /opt/firefox ] || [ -d /snap/firefox ] || command -v firefox >/dev/null 2>&1; } && found+=("Firefox")

    if [ "${#found[@]}" -eq 0 ]; then
        dim "No supported browser detected - policies are still written so they apply on install."
    else
        dim "Detected: ${found[*]}"
    fi
}

apply_chromium() {
    local dir content
    content="$(build_chromium_json)"
    for dir in "${CHROMIUM_DIRS[@]}"; do
        install_content "$dir/nitechspark-upload-block.json" "$content"
    done
}

apply_firefox() {
    if [ "$SKIP_FIREFOX" -eq 1 ]; then
        dim "Firefox: skipped (--skip-firefox)."
        return 0
    fi
    if ! { [ -d /usr/lib/firefox ] || [ -d /usr/lib64/firefox ] || [ -d /opt/firefox ] || [ -d /snap/firefox ] || command -v firefox >/dev/null 2>&1; }; then
        dim "Firefox: not installed, skipping policies.json."
        return 0
    fi
    merge_firefox_policy "$FIREFOX_POLICY_FILE" || true
}

apply_usb() {
    if [ "$SKIP_USB" -eq 1 ]; then
        dim "USB: skipped (--skip-usb)."
        return 0
    fi
    install_content "$MODPROBE_FILE" "$(build_modprobe_conf)"
    install_content "$UDEV_FILE" "$(build_udev_rule)"

    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s reload udev and unload usb-storage\n' "$C_DIM" "$C_RESET"
        return 0
    fi

    if [ "$RELOAD_UDEV" -eq 1 ] && command -v udevadm >/dev/null 2>&1; then
        udevadm control --reload-rules 2>/dev/null || warn "udevadm control --reload-rules failed."
        udevadm trigger 2>/dev/null || warn "udevadm trigger failed."
    fi
    modprobe -r usb-storage 2>/dev/null || dim "usb-storage is in use; it stays blocked after the next reboot."
}

apply_all() {
    [ "$DRY_RUN" -eq 1 ] || need_root
    build_blocklist
    [ "$DRY_RUN" -eq 1 ] || init_state

    say ""
    say "${C_CYAN}NitechSpark Upload Block ${VERSION} - Linux${C_RESET}"
    [ "$DRY_RUN" -eq 1 ] && warn "Dry run: no files will be written."
    dim "$(uname -srm)"
    say ""
    dim "Blocklist: ${#BLOCKED[@]} hosts ($(printf '%s' "${#ALLOWED_HOSTS[@]}") allowed exceptions)"
    say ""

    detect_browsers
    say ""
    say "Chromium-family policies"
    apply_chromium

    say ""
    say "Firefox policy"
    apply_firefox

    say ""
    say "Removable storage"
    apply_usb

    say ""
    if [ "$DRY_RUN" -eq 1 ]; then
        say "Dry run complete. Re-run without --dry-run as root to apply."
        return 0
    fi
    say "Applied. Reboot (or re-plug the drive) so the USB rule takes effect."
    say "Verify with: sudo $PROGRAM --status"
    say "Undo with:   sudo $PROGRAM --rollback"
    dim "Reminder: browser policy removes the UI, not the socket. See docs/02-Network-Layer.md."
}

# ---------------------------------------------------------------------------
# Status
# ---------------------------------------------------------------------------
status_all() {
    local fails=0 warns=0 dir count file chromium_files=0
    say ""
    say "${C_CYAN}NitechSpark Upload Block ${VERSION} - status${C_RESET}"
    dim "$(uname -srm)"
    say ""

    for dir in "${CHROMIUM_DIRS[@]}"; do
        file="$dir/nitechspark-upload-block.json"
        if [ ! -f "$file" ]; then
            dim "  - ${file#/etc/} not present"
            continue
        fi
        chromium_files=$((chromium_files + 1))
        if grep -q '"AllowFileSelectionDialogs": *false' "$file"; then
            count="$(grep -o '"\*://' "$file" 2>/dev/null | wc -l | tr -d ' ')"
            if [ "$count" -gt 0 ]; then
                ok "Chromium policy ${file#/etc/} (${count} patterns)"
            else
                bad "Chromium policy ${file#/etc/} has no URLBlocklist"
                fails=$((fails + 1))
            fi
        else
            bad "Chromium policy ${file#/etc/} does not disable file dialogs"
            fails=$((fails + 1))
        fi
    done

    if [ "$chromium_files" -eq 0 ]; then
        bad "No Chromium-family policy found"
        fails=$((fails + 1))
    fi

    if [ -f "$FIREFOX_POLICY_FILE" ]; then
        if grep -q '"AllowFileSelectionDialogs": *false' "$FIREFOX_POLICY_FILE"; then
            ok "Firefox policies.json (file dialogs disabled)"
        else
            bad "Firefox policies.json does not disable file dialogs"
            fails=$((fails + 1))
        fi
        if grep -q '"WebsiteFilter"' "$FIREFOX_POLICY_FILE"; then
            ok "Firefox WebsiteFilter present"
        else
            warn "Firefox WebsiteFilter missing"
            warns=$((warns + 1))
        fi
    else
        warn "Firefox policies.json not written"
        warns=$((warns + 1))
    fi

    if [ -f "$MODPROBE_FILE" ] && grep -q '^install usb-storage /bin/false' "$MODPROBE_FILE"; then
        ok "USB mass-storage driver refused"
    else
        bad "USB mass-storage driver policy missing"
        fails=$((fails + 1))
    fi

    if [ -f "$UDEV_FILE" ]; then
        ok "udev rule for USB storage present"
    else
        bad "udev rule for USB storage missing"
        fails=$((fails + 1))
    fi

    if command -v lsmod >/dev/null 2>&1 && lsmod 2>/dev/null | grep -q '^usb_storage'; then
        warn "usb_storage module is still loaded - reboot to apply"
        warns=$((warns + 1))
    else
        ok "usb_storage module not loaded"
    fi

    if [ -f "$MANIFEST" ] && [ -s "$MANIFEST" ]; then
        ok "Rollback manifest present ($(wc -l < "$MANIFEST" | tr -d ' ') entries)"
    else
        warn "No rollback manifest"
        warns=$((warns + 1))
    fi

    say ""
    say "Result: $fails failed, $warns warnings"
    say ""
    if [ "$fails" -gt 0 ]; then
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Rollback
# ---------------------------------------------------------------------------
rollback_all() {
    need_root
    if [ ! -s "$MANIFEST" ]; then
        warn "No manifest at $MANIFEST - nothing to roll back."
        return 0
    fi

    say ""
    say "${C_CYAN}Rolling back NitechSpark Upload Block${C_RESET}"

    local path state name mode
    while IFS=$'\t' read -r path state name mode; do
        [ -z "${path:-}" ] && continue
        case "$state" in
            present)
                if [ -f "$BACKUP_DIR/$name" ]; then
                    mkdir -p -- "$(dirname -- "$path")"
                    cp -a -- "$BACKUP_DIR/$name" "$path"
                    [ -n "$mode" ] && chmod "$mode" "$path" 2>/dev/null || true
                    info "  restored $path"
                else
                    warn "  backup missing for $path"
                fi
                ;;
            absent)
                rm -f -- "$path" && info "  removed $path"
                ;;
            dir)
                rmdir --ignore-fail-on-non-empty -- "$path" 2>/dev/null && info "  removed dir $path" || true
                ;;
        esac
    done < <(tac "$MANIFEST")

    if [ -f "$UDEV_FILE" ] || command -v udevadm >/dev/null 2>&1; then
        udevadm control --reload-rules 2>/dev/null || true
        udevadm trigger 2>/dev/null || true
    fi

    mv -f -- "$MANIFEST" "$STATE_DIR/manifest.rolledback-$(date +%Y%m%d-%H%M%S).tsv" 2>/dev/null || true
    say ""
    say "Rollback complete. Reboot to re-enable USB mass storage."
    say ""
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
case "$MODE" in
    apply)    apply_all ;;
    status)   status_all ;;
    rollback) rollback_all ;;
    *)        die "Unknown mode: $MODE" ;;
esac
