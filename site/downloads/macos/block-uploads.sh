#!/usr/bin/env bash
#
# NitechSpark Upload Block - macOS endpoint deployment
#
# Removes the ability to upload files from a Mac:
#   * Chrome, Chrome Beta, Edge, Brave and Vivaldi lose the file picker and get a
#     URL blocklist for cloud storage, webmail, paste and remote-access sites.
#   * Firefox gets the same through /Library/Application Support/Mozilla/policies/policies.json.
#   * External disks, USB flash drives and optical media are denied by a
#     configuration profile (UploadBlock.mobileconfig).
#
# Every file it creates or edits is backed up first, so --rollback restores the
# exact previous state. Run --dry-run to see the plan without touching anything.
#
# Usage:
#   sudo ./block-uploads.sh --dry-run
#   sudo ./block-uploads.sh
#   ./block-uploads.sh --status           # no root needed
#   sudo ./block-uploads.sh --rollback
#
# Version 1.1.0

set -euo pipefail

VERSION="1.1.0"
PROGRAM="$(basename -- "$0")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

MANAGED_DIR="/Library/Managed Preferences"
STATE_DIR="/Library/Application Support/NitechSpark/UploadBlock"
BACKUP_DIR="$STATE_DIR/backup"
MANIFEST="$STATE_DIR/manifest.tsv"
PROFILE_FILE="$SCRIPT_DIR/UploadBlock.mobileconfig"
PROFILE_ID="com.nitechspark.uploadblock"
FIREFOX_POLICY_DIR="/Library/Application Support/Mozilla/policies"
FIREFOX_POLICY_FILE="$FIREFOX_POLICY_DIR/policies.json"
AIRDROID_PLIST="/Library/Preferences/com.apple.NetworkBrowser"

MODE="apply"
DRY_RUN=0
SKIP_MEDIA=0
SKIP_FIREFOX=0
SKIP_AIRDROP=0
BLOCK_CHAT=0
HOSTS_FILE=""
ALLOWED_HOSTS=()
DOMAINS=()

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
info() { printf '  %s\n' "$*"; }
ok()   { printf '%s[PASS]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
bad()  { printf '%s[FAIL]%s %s\n' "$C_RED" "$C_RESET" "$*"; }
dim()  { printf '%s%s%s\n' "$C_DIM" "$*" "$C_RESET"; }
die()  { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }

usage() {
    cat <<'USAGE'
NitechSpark Upload Block - macOS endpoint deployment

Usage:
  sudo ./block-uploads.sh --dry-run
  sudo ./block-uploads.sh
  ./block-uploads.sh --status
  sudo ./block-uploads.sh --rollback

Options:
  --dry-run              Print what would change, write nothing.
  --status               Read-only PASS/FAIL report (no root needed).
  --rollback             Restore every file and remove the profile.
  --allow HOST[,HOST]    Keep these hosts reachable (repeatable).
  --block-chat           Also block web chat / AI tools that accept uploads.
  --skip-media           Do not install the external-media profile.
  --skip-firefox         Do not touch Firefox policies.
  --skip-airdrop         Do not touch the AirDrop preference.
  --hosts-file PATH      Read extra blocklist hosts from PATH.
  -h, --help             Show this help.

Keep UploadBlock.mobileconfig next to this script: it is the piece that
denies external storage. On macOS 11+ the profile needs a one-time approval
in System Settings > General > Device Management.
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
        --skip-media)   SKIP_MEDIA=1 ;;
        --skip-firefox) SKIP_FIREFOX=1 ;;
        --skip-airdrop) SKIP_AIRDROP=1 ;;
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
        mode="$(stat -f '%Lp' "$path" 2>/dev/null || echo 644)"
        cp -p -- "$path" "$BACKUP_DIR/$name"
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
    mkdir -p -- "$STATE_DIR" "$BACKUP_DIR"
    [ -f "$MANIFEST" ] || : > "$MANIFEST"
    chmod 0700 "$STATE_DIR" 2>/dev/null || true
}

write_plist_domain() {
    local domain="$1" plist="$MANAGED_DIR/$1.plist"
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s set %s (AllowFileSelectionDialogs=false, %s URL patterns)\n' \
            "$C_DIM" "$C_RESET" "$domain" "${#PATTERNS[@]}"
        return 0
    fi
    stage_dir "$MANAGED_DIR"
    stage_file "$plist"
    defaults write "$MANAGED_DIR/$domain" AllowFileSelectionDialogs -bool false
    defaults write "$MANAGED_DIR/$domain" DnsOverHttpsMode -string off
    defaults write "$MANAGED_DIR/$domain" URLBlocklist -array "${PATTERNS[@]}"
    chmod 0644 "$plist" 2>/dev/null || true
    chown root:wheel "$plist" 2>/dev/null || true
    printf '  wrote %s\n' "$plist"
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
    local raw=() line host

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

    BLOCKED=()
    for line in "${raw[@]}"; do
        line="${line%%#*}"
        host="$(printf '%s' "$line" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]' | sed 's#\.$##')"
        [ -z "$host" ] && continue
        [[ "$host" =~ ^[a-z0-9.-]+$ ]] || continue
        host_allowed "$host" && continue
        BLOCKED+=("$host")
    done

    local -a unique=()
    while IFS= read -r host; do
        [ -n "$host" ] && unique+=("$host")
    done < <(printf '%s\n' ${BLOCKED[@]+"${BLOCKED[@]}"} | awk 'NF && !seen[$0]++')
    BLOCKED=(${unique[@]+"${unique[@]}"})

    PATTERNS=()
    for host in ${BLOCKED[@]+"${BLOCKED[@]}"}; do
        PATTERNS+=("*://$host/*" "*://*.$host/*")
    done
}

# ---------------------------------------------------------------------------
# Firefox policy
# ---------------------------------------------------------------------------
build_firefox_json() {
    local first=1 host
    printf '{\n  "policies": {\n'
    printf '    "AllowFileSelectionDialogs": false,\n'
    printf '    "DNSOverHTTPS": { "Enabled": false },\n'
    printf '    "DisableDeveloperTools": true,\n'
    printf '    "WebsiteFilter": {\n      "Block": [\n'
    for host in ${BLOCKED[@]+"${BLOCKED[@]}"}; do
        if [ "$first" -eq 1 ]; then first=0; else printf ',\n'; fi
        printf '        "*://*.%s/*"' "$host"
    done
    printf '\n      ],\n      "Exceptions": []\n    }\n  }\n}\n'
}

apply_firefox() {
    if [ "$SKIP_FIREFOX" -eq 1 ]; then
        dim "Firefox: skipped (--skip-firefox)."
        return 0
    fi
    if [ ! -d "/Applications/Firefox.app" ]; then
        dim "Firefox: not installed, skipping policies.json."
        return 0
    fi

    local existing=0
    if [ -f "$FIREFOX_POLICY_FILE" ] && [ -s "$FIREFOX_POLICY_FILE" ]; then
        existing=1
    fi

    if [ "$existing" -eq 0 ]; then
        install_content "$FIREFOX_POLICY_FILE" "$(build_firefox_json)"
        return 0
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s merge Firefox policy into %s (%s hosts)\n' \
            "$C_DIM" "$C_RESET" "$FIREFOX_POLICY_FILE" "${#BLOCKED[@]}"
        return 0
    fi

    if ! python3 -c 'import json' >/dev/null 2>&1; then
        warn "python3 is not available, so the existing Firefox policy was left alone."
        warn "Install the Command Line Tools (xcode-select --install), then re-run,"
        warn "or merge $FIREFOX_POLICY_FILE by hand."
        return 0
    fi

    stage_dir "$(dirname -- "$FIREFOX_POLICY_FILE")"
    stage_file "$FIREFOX_POLICY_FILE"

    FF_FILE="$FIREFOX_POLICY_FILE" FF_BLOCK="$(printf '%s\n' ${BLOCKED[@]+"${BLOCKED[@]}"})" python3 - <<'PY'
import json
import os

path = os.environ["FF_FILE"]
hosts = [line.strip() for line in os.environ["FF_BLOCK"].splitlines() if line.strip()]

with open(path, "r", encoding="utf-8") as handle:
    data = json.load(handle)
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
    printf '  merged %s\n' "$FIREFOX_POLICY_FILE"
}

# ---------------------------------------------------------------------------
# External media profile
# ---------------------------------------------------------------------------
apply_media() {
    if [ "$SKIP_MEDIA" -eq 1 ]; then
        dim "External media: skipped (--skip-media)."
        return 0
    fi
    if [ ! -f "$PROFILE_FILE" ]; then
        warn "UploadBlock.mobileconfig not found next to the script - external storage NOT blocked."
        warn "Copy it beside this script and re-run, or install it through your MDM."
        return 0
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s install configuration profile %s\n' "$C_DIM" "$C_RESET" "$PROFILE_ID"
        return 0
    fi

    if profiles install -path "$PROFILE_FILE" >/dev/null 2>&1 \
        || profiles -I -p "$PROFILE_FILE" >/dev/null 2>&1; then
        printf '  installed profile %s\n' "$PROFILE_ID"
    else
        warn "The profile needs approval on this macOS version."
        warn "Open $PROFILE_FILE, approve it in System Settings > General > Device Management,"
        warn "then re-run: sudo $PROGRAM --status"
    fi
}

apply_airdrop() {
    if [ "$SKIP_AIRDROP" -eq 1 ]; then
        dim "AirDrop: skipped (--skip-airdrop)."
        return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  %s[dry-run]%s disable AirDrop in %s.plist\n' "$C_DIM" "$C_RESET" "$AIRDROID_PLIST"
        return 0
    fi
    stage_file "$AIRDROID_PLIST.plist"
    defaults write "$AIRDROID_PLIST" DisableAirDrop -bool true
    printf '  wrote %s.plist (best effort; per-user settings can override it)\n' "$AIRDROID_PLIST"
}

# ---------------------------------------------------------------------------
# Apply
# ---------------------------------------------------------------------------
detect_browsers() {
    local found=()
    [ -d "/Applications/Google Chrome.app" ] && { found+=("Chrome"); DOMAINS+=("com.google.Chrome"); }
    [ -d "/Applications/Google Chrome Beta.app" ] && { found+=("Chrome Beta"); DOMAINS+=("com.google.Chrome.beta"); }
    [ -d "/Applications/Microsoft Edge.app" ] && { found+=("Edge"); DOMAINS+=("com.microsoft.Edge"); }
    [ -d "/Applications/Brave Browser.app" ] && { found+=("Brave"); DOMAINS+=("com.brave.Browser"); }
    [ -d "/Applications/Vivaldi.app" ] && { found+=("Vivaldi"); DOMAINS+=("com.vivaldi.Vivaldi"); }

    if [ "${#found[@]}" -eq 0 ]; then
        dim "No supported Chromium browser detected - writing Chrome and Edge policies anyway."
        DOMAINS=("com.google.Chrome" "com.microsoft.Edge")
    else
        dim "Detected: ${found[*]}"
    fi
}

apply_all() {
    [ "$DRY_RUN" -eq 1 ] || need_root
    build_blocklist
    [ "$DRY_RUN" -eq 1 ] || init_state

    say ""
    say "${C_CYAN}NitechSpark Upload Block ${VERSION} - macOS${C_RESET}"
    [ "$DRY_RUN" -eq 1 ] && warn "Dry run: no files will be written."
    dim "$(sw_vers -productName 2>/dev/null || echo macOS) $(sw_vers -productVersion 2>/dev/null || true)"
    say ""
    dim "Blocklist: ${#BLOCKED[@]} hosts (${#ALLOWED_HOSTS[@]} allowed exceptions)"
    say ""

    detect_browsers
    say ""
    say "Chromium-family managed preferences"
    local domain
    for domain in "${DOMAINS[@]}"; do
        write_plist_domain "$domain"
    done

    say ""
    say "Firefox policy"
    apply_firefox

    say ""
    say "External storage"
    apply_media

    say ""
    say "AirDrop"
    apply_airdrop

    if [ "$DRY_RUN" -eq 0 ]; then
        killall cfprefsd 2>/dev/null || true
        say ""
        say "Applied. Quit and reopen the browsers, then check chrome://policy."
        say "Verify with: $PROGRAM --status"
        say "Undo with:   sudo $PROGRAM --rollback"
        dim "Reminder: browser policy removes the UI, not the socket. See docs/02-Network-Layer.md."
    else
        say ""
        say "Dry run complete. Re-run without --dry-run as root to apply."
    fi
}

# ---------------------------------------------------------------------------
# Status
# ---------------------------------------------------------------------------
read_domain_flag() {
    local domain="$1"
    defaults read "$MANAGED_DIR/$domain" AllowFileSelectionDialogs 2>/dev/null || echo "missing"
}

count_domain_patterns() {
    local out
    out="$(defaults read "$MANAGED_DIR/$1" URLBlocklist 2>/dev/null | grep -c '://' || true)"
    printf '%s' "${out:-0}"
}

status_all() {
    local fails=0 warns=0 domain flag count checked=0
    say ""
    say "${C_CYAN}NitechSpark Upload Block ${VERSION} - status${C_RESET}"
    dim "$(sw_vers -productName 2>/dev/null || echo macOS) $(sw_vers -productVersion 2>/dev/null || true)"
    say ""

    local status_domains
    status_domains=("com.google.Chrome" "com.microsoft.Edge" "com.brave.Browser" "com.vivaldi.Vivaldi" "com.google.Chrome.beta")
    for domain in "${status_domains[@]}"; do
        if [ ! -f "$MANAGED_DIR/$domain.plist" ]; then
            continue
        fi
        checked=$((checked + 1))
        flag="$(read_domain_flag "$domain")"
        count="$(count_domain_patterns "$domain")"
        if [ "$flag" = "0" ] && [ "$count" -gt 0 ]; then
            ok "$domain (file dialogs disabled, $count URL patterns)"
        else
            bad "$domain (file dialogs=$flag, $count URL patterns)"
            fails=$((fails + 1))
        fi
    done
    if [ "$checked" -eq 0 ]; then
        bad "No managed browser preferences found"
        fails=$((fails + 1))
    fi

    if [ -d "/Applications/Firefox.app" ]; then
        if [ -f "$FIREFOX_POLICY_FILE" ] && grep -q '"AllowFileSelectionDialogs": *false' "$FIREFOX_POLICY_FILE"; then
            ok "Firefox policies.json (file dialogs disabled)"
        else
            bad "Firefox installed but policy does not disable file dialogs"
            fails=$((fails + 1))
        fi
    else
        dim "Firefox not installed"
    fi

    if profiles show -type configuration 2>/dev/null | grep -q "$PROFILE_ID"; then
        ok "External media profile installed"
    else
        bad "External media profile not installed (USB/external disks can mount)"
        fails=$((fails + 1))
    fi

    if defaults read "$AIRDROID_PLIST" DisableAirDrop 2>/dev/null | grep -qx '1'; then
        ok "AirDrop disabled at system level"
    else
        warn "AirDrop system pref not set (per-user or Control Center may still allow it)"
        warns=$((warns + 1))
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

    say ""
    say "${C_CYAN}Rolling back NitechSpark Upload Block${C_RESET}"

    if [ -s "$MANIFEST" ]; then
        local path state name mode
        while IFS=$'\t' read -r path state name mode; do
            [ -z "${path:-}" ] && continue
            case "$state" in
                present)
                    if [ -f "$BACKUP_DIR/$name" ]; then
                        mkdir -p -- "$(dirname -- "$path")"
                        cp -p -- "$BACKUP_DIR/$name" "$path"
                        info "  restored $path"
                    else
                        warn "  backup missing for $path"
                    fi
                    ;;
                absent)
                    rm -f -- "$path" && info "  removed $path"
                    ;;
                dir)
                    rmdir -- "$path" 2>/dev/null && info "  removed dir $path" || true
                    ;;
            esac
        done < <(tac "$MANIFEST")
    else
        warn "No manifest at $MANIFEST"
    fi

    if profiles remove -identifier "$PROFILE_ID" >/dev/null 2>&1 \
        || profiles -R -p "$PROFILE_ID" >/dev/null 2>&1; then
        info "  removed profile $PROFILE_ID"
    else
        dim "Profile $PROFILE_ID was not installed (or needs manual removal)."
    fi

    killall cfprefsd 2>/dev/null || true

    if [ -f "$MANIFEST" ]; then
        mv -f -- "$MANIFEST" "$STATE_DIR/manifest.rolledback-$(date +%Y%m%d-%H%M%S).tsv" 2>/dev/null || true
    fi
    say ""
    say "Rollback complete. Reboot if the media profile was installed."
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
