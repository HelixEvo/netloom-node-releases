#!/usr/bin/env bash
# Enroll optional lab and Canvas storage in the single NetLoom node service.
set +x
set +a
set -euo pipefail
umask 077
# The release builder pins the attached installer to its node package tag.
release_selector=latest

die() { printf 'NetLoom Canvas: %s\n' "$*" >&2; exit 1; }
usage() { printf 'Usage: sudo bash install-canvas-role.sh HTTPS_DASHBOARD_ORIGIN CONNECTOR_UUID\n       sudo bash install-canvas-role.sh --disable\n'; }

pkg_status() {
    dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true
}

read_setting() {
    # Only interpret these literal settings; never source a credentials file.
    awk -v wanted="$1" '{
        eq=index($0,"="); if (!eq) next
        key=substr($0,1,eq-1); gsub(/^[[:space:]]+|[[:space:]]+$/,"",key)
        if (key != wanted) next
        value=substr($0,eq+1); gsub(/^[[:space:]]+|[[:space:]]+$/,"",value)
        q=substr(value,1,1)
        if (length(value)>=2 && (q=="\047" || q=="\"") && substr(value,length(value))==q) value=substr(value,2,length(value)-2)
        result=value
    } END {print result}' "$2"
}

published_package() {
    local repo=HelixEvo/netloom-node-releases file="netloom-node-storage_${arch}.deb" release metadata tag digest size
    release="$work/private/release.json"
    curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 120 --max-filesize 4194304 \
        -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$repo/releases/$release_selector" -o "$release"
    metadata=$(python3 - "$release" "$repo" "$file" <<'PY'
import json, re, sys
from pathlib import Path
try:
    release = json.loads(Path(sys.argv[1]).read_bytes())
    repo, name = sys.argv[2:]
    tag = release['tag_name']
    if release['draft'] is not False or release['prerelease'] is not False or not re.fullmatch(r'v(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}-[1-9][0-9]{0,8}', tag):
        raise ValueError
    [asset] = [a for a in release['assets'] if a['name'] == name]
    if (asset['state'] != 'uploaded' or type(asset['size']) is not int or not 0 < asset['size'] <= 256 * 1024 * 1024
            or not re.fullmatch(r'sha256:[0-9a-f]{64}', asset['digest'])
            or asset['browser_download_url'] != f'https://github.com/{repo}/releases/download/{tag}/{name}'):
        raise ValueError
except (KeyError, TypeError, ValueError):
    sys.exit('The latest published node release has no verified storage-only package for this machine.')
print(tag,asset['digest'][7:],asset['size'])
PY
    )
    read -r tag digest size <<< "$metadata"
    [[ $release_selector == latest || $release_selector == "tags/$tag" ]] || die 'Unexpected node release tag.'
    dpkg --compare-versions "${tag#v}" ge "$minimum_version" || die "This storage layout requires node package $minimum_version or later."
    local deb="$work/$file"
    curl -qfsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 240 --max-filesize "$size" \
        "https://github.com/$repo/releases/download/$tag/$file" -o "$deb"
    [[ $(stat -c %s "$deb") == "$size" ]] || die 'Package size mismatch.'
    printf '%s  %s\n' "$digest" "$deb" | sha256sum --check --status || die 'Package digest mismatch.'
    [[ $(dpkg-deb -f "$deb" Package) == netloom-node-storage && $(dpkg-deb -f "$deb" Version) == "${tag#v}" &&
       $(dpkg-deb -f "$deb" Architecture) == "$arch" ]] || die 'Package metadata mismatch.'
    chmod 0644 "$deb"
    (umask 022; apt-get update && apt-get install --yes --no-remove "$deb")
}

if [[ ${1:-} == --help ]]; then usage; exit 0; fi
if [[ $# == 1 && $1 == --disable ]]; then
    operation=disable
elif [[ $# == 2 ]]; then
    operation=enroll
    origin=$1 connector=$2
    origin_re='^https://([a-zA-Z0-9.-]+|\[[a-fA-F0-9:.]+\])(:[0-9]+)?$'
    uuid_re='^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
    [[ $origin =~ $origin_re && $connector =~ $uuid_re ]] || die 'Use the HTTPS dashboard origin and connector ID from the wizard.'
else
    usage >&2; exit 2
fi
[[ $EUID == 0 && -d /run/systemd/system ]] || die 'Run on the Linux node with sudo and systemd.'
exec 9>/run/netloom-node-bootstrap.lock
flock -n 9 || die 'Another node installer is running.'
settings=/etc/netloom/canvas-storage.env
paused=$settings.disabled
if [[ -e /etc/netloom || -L /etc/netloom ]]; then
    [[ -d /etc/netloom && ! -L /etc/netloom && $(stat -c %u /etc/netloom) == 0 ]] &&
        (( (8#$(stat -c %a /etc/netloom) & 022) == 0 )) || die 'Expected a root-controlled directory at /etc/netloom.'
fi
for f in "$settings" "$paused"; do
    [[ ! -L $f && ( ! -e $f || ( -f $f && $(stat -c %u "$f") == 0 && $(stat -c %a "$f") == 600 ) ) ]] ||
        die "Expected a private, root-owned regular file at $f."
done
if [[ -e /etc/systemd/system/netloom-canvas-storage.service || -L /etc/systemd/system/netloom-canvas-storage.service || -e /usr/lib/systemd/system/netloom-canvas-storage.service ]] ||
   systemctl is-active --quiet netloom-canvas-storage.service; then
    die 'An independent Canvas storage service is installed. Preserve its registration and data; this installer will not replace it.'
fi
if [[ $operation == disable ]]; then
    if [[ -e $settings ]]; then
        [[ ! -e $paused ]] || die 'Two saved configurations exist. Resolve them before disabling storage.'
        mv -T -- "$settings" "$paused"
    fi
    echo 'Company storage is disabled. The node will close its storage connection. Saved labs, diagrams and compute settings are retained.'
    exit 0
fi

compute_status=$(pkg_status netloom-node)
storage_status=$(pkg_status netloom-node-storage)
if [[ $compute_status == installed ]]; then variant=compute
elif [[ $storage_status == installed ]]; then variant=storage
elif [[ $compute_status =~ ^(half-installed|unpacked|half-configured|triggers-awaited|triggers-pending)$ ]]; then
    die 'Finish the existing compute package installation through its normal update path, then rerun Canvas setup.'
elif [[ $storage_status =~ ^(half-installed|unpacked|half-configured|triggers-awaited|triggers-pending)$ ]]; then
    variant=repair
else
    variant=new
    for f in /usr/bin/netloom-node /usr/local/bin/netloom-node /etc/systemd/system/netloom-node.service /run/systemd/system/netloom-node.service /etc/blocpow/netloom.env; do
        [[ ! -e $f && ! -L $f ]] || die "An existing node installation was found at $f. Upgrade it through its original installation method."
    done
fi
check_node_capability() {
    local pid
    /usr/bin/netloom-node "$capability" >/dev/null 2>&1 ||
        die "Update the node to a storage-capable package ($minimum_version or later), then rerun setup."
    if systemctl is-active --quiet netloom-node.service; then
        pid=$(systemctl show netloom-node.service --property=MainPID --value)
        [[ $pid =~ ^[1-9][0-9]*$ ]] && "/proc/$pid/exe" "$capability" >/dev/null 2>&1 ||
            die 'The running node still needs its scheduled package restart. Complete its normal upgrade and rerun setup.'
    fi
}

arch=$(dpkg --print-architecture)
[[ $arch == amd64 || $arch == arm64 ]] || die 'Supported Linux architectures are amd64 and arm64.'
account=netloom-canvas-storage
default_data=/var/lib/netloom-storage
data=$default_data
legacy_data=/var/lib/netloom-canvas-storage
source_config=
for f in "$settings" "$paused"; do
    if [[ -e $f ]]; then
        [[ -z $source_config ]] || die 'Both active and paused enrollments exist. Resolve them before enrolling.'
        [[ $(read_setting NETLOOM_CANVAS_STORAGE_ID "$f") == "$connector" &&
           $(read_setting NETLOOM_CANVAS_STORAGE_DASHBOARD "$f") == "$origin" ]] ||
            die 'This machine belongs to a different Canvas registration. Its files and configuration have been left alone.'
        source_config=$f
    fi
done
if [[ -n $source_config ]]; then
    configured=$(read_setting NETLOOM_CANVAS_STORAGE_DIR "$source_config")
    # Previously issued enrollments without DIR always used the legacy root.
    data=${configured:-$legacy_data}
elif [[ -e $legacy_data || -L $legacy_data ]] || findmnt --fstab --mountpoint "$legacy_data" >/dev/null; then
    [[ -d $legacy_data && ! -L $legacy_data ]] || die "Check the legacy storage path at $legacy_data before enrolling."
    legacy_entry=$(find "$legacy_data" -mindepth 1 -maxdepth 1 ! -name lost+found -print -quit)
    [[ -z $legacy_entry ]] || die "Existing data at $legacy_data has no matching registration. Restore its environment file before enrolling."
    if mountpoint -q -- "$legacy_data" || findmnt --fstab --mountpoint "$legacy_data" >/dev/null; then
        [[ ! -e $data && ! -L $data ]] && ! findmnt --fstab --mountpoint "$data" >/dev/null ||
            die "Both storage locations are present. Choose the intended mount before enrolling."
        data=$legacy_data
    fi
fi
[[ $data == /* && $data != / && ! -L $data && ( ! -e $data || -d $data ) ]] || die 'Expected a dedicated absolute storage directory.'
[[ -z $source_config || -d $data ]] || die "Restore the registered storage volume at $data before enrolling."
if findmnt --fstab --mountpoint "$data" >/dev/null && ! mountpoint -q -- "$data"; then
    die "Mount the configured storage volume at $data before enrolling."
fi
if [[ -z $source_config && -d $data ]]; then
    first_entry=$(find "$data" -mindepth 1 -maxdepth 1 ! -name lost+found -print -quit)
    [[ -z $first_entry ]] || die "Existing data at $data has no matching registration. Restore its environment file before enrolling."
fi
capability=--supports-canvas-storage
minimum_version=0.9.47-1
if [[ -z $source_config || -e $data/canvas || -L $data/canvas || ( $data == "$default_data" && ! -d $data/documents ) ]]; then
    capability=--supports-company-storage-layout
    minimum_version=0.9.50-1
fi
if [[ $variant == compute || $variant == storage ]]; then check_node_capability; fi
unset enrollment_token
printf 'Enter the connector token from Canvas (input hidden): ' >/dev/tty
IFS= read -rs enrollment_token </dev/tty || die 'A terminal is required.'
printf '\n' >/dev/tty
[[ $enrollment_token =~ ^[0-9a-f]{64}$ ]] || die 'Expected the 64-character token shown by Canvas.'
status=$(printf 'Authorization: Bearer %s\n' "$enrollment_token" |
    curl -q -sS --proto '=https' --connect-timeout 15 --max-time 30 -X POST \
        --header @- -o /dev/null -w '%{http_code}' "$origin/api/canvas-storage-install/$connector/verify") ||
    die 'Could not contact the dashboard to verify the token.'
[[ $status == 204 ]] || die "The dashboard could not verify the connector (HTTP $status)."

work=$(mktemp -d)
chmod 0755 "$work"
mkdir -m 0700 "$work/private"
env_tmp=
cleanup() { rm -rf -- "$work"; if [[ -n $env_tmp ]]; then rm -f -- "$env_tmp"; fi; }
trap cleanup EXIT
if [[ $variant == new || $variant == repair ]]; then
    published_package
    check_node_capability
fi
getent passwd "$account" >/dev/null || useradd --system --user-group --home-dir "$data" --no-create-home --shell /usr/sbin/nologin "$account"
case "$(getent passwd "$account" | cut -d: -f7)" in */nologin|*/false) ;; *) die 'Canvas storage requires a dedicated service account.' ;; esac
[[ $(id -u "$account") != 0 && $(id -g "$account") != 0 && $(id -gn "$account") == "$account" ]] || die 'Canvas storage needs its own unprivileged account and group.'
if [[ -d $data ]]; then
    if [[ -n $source_config ]]; then
        [[ $(stat -c %u "$data") == "$(id -u "$account")" && $(stat -c %a "$data") == 700 ]] ||
            die 'Check ownership and private permissions on the existing storage directory.'
    else
        chown "$account:$account" -- "$data"
        chmod 0700 -- "$data"
    fi
else
    install -d -m 0700 -o "$account" -g "$account" -- "$data"
fi
[[ -d /etc/netloom ]] || install -d -m 0755 /etc/netloom
env_tmp=$(mktemp /etc/netloom/.canvas-enroll.XXXXXXXX)
if [[ -n $source_config ]]; then
    awk '!/^[[:space:]]*NETLOOM_CANVAS_STORAGE_(TOKEN|DIR)[[:space:]]*=/{ print }' "$source_config" > "$env_tmp"
else
    printf 'NETLOOM_CANVAS_STORAGE_DASHBOARD=%s\nNETLOOM_CANVAS_STORAGE_ID=%s\n' "$origin" "$connector" > "$env_tmp"
fi
printf 'NETLOOM_CANVAS_STORAGE_DIR=%s\nNETLOOM_CANVAS_STORAGE_TOKEN=%s\n' "$data" "$enrollment_token" >> "$env_tmp"
unset enrollment_token
mv -T -- "$env_tmp" "$settings"
env_tmp=
rm -f -- "$paused"
if [[ $variant == compute ]]; then
    printf 'Company storage configured. The compute daemon will pick it up while running or on its next normal start.\n'
else
    systemctl enable --now netloom-node.service
fi
printf 'Check the connector status in My nodes or NetLoom Canvas.\n'
printf 'Company storage directory: %s\n' "$data"
