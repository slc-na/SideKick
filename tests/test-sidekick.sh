#!/bin/bash
# Self-contained SideKick CI test suite.
# Tests:
#   1. Makefile staging (make all + make DESTDIR=... install)
#   2. SideKick branding override & double-source safety (ocs-functions + drbl-ocs.conf)
#   3. Bootloader GRUB & Syslinux rebrand transforms
#   4. sidekick-web client/log/job parsers (fixture unit tests)
#   5. sidekick-web live HTTP server integration & clean shutdown

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

PYTHON_BIN=""
for cand in python3 python; do
  if command -v "$cand" >/dev/null 2>&1; then
    PYTHON_BIN="$cand"
    break
  fi
done
[ -n "$PYTHON_BIN" ] || { echo "FAIL: python3/python not found" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "=================================================="
echo "1/5 Testing Makefile staging (make DESTDIR install)"
echo "=================================================="
# Copy repo to temp workdir so `make all` symlinks never dirty the working tree
mkdir -p "$TMP_DIR/repo" "$TMP_DIR/stage"
cp -a Makefile sbin bin conf scripts setup samples prerun postrun doc "$TMP_DIR/repo/"
(
  cd "$TMP_DIR/repo"
  make all >/dev/null
  make DESTDIR="$TMP_DIR/stage" install >/dev/null
)

for expected in \
  usr/sbin/sidekick-web \
  usr/sbin/ocs-live-feed-img \
  usr/sbin/ocs-live-boot-menu \
  usr/sbin/clonezilla \
  usr/sbin/prep-ocsroot \
  usr/sbin/cnvt-ocs-dev \
  usr/bin/ocs-blk-dev-info \
  usr/share/drbl/sbin/ocs-functions \
  etc/drbl/drbl-ocs.conf; do
  if [ ! -e "$TMP_DIR/stage/$expected" ]; then
    echo "FAIL: Missing installed artifact: $expected" >&2
    exit 1
  fi
done
echo "PASS: Makefile staged all expected scripts, configs, and symlinks."

echo "=================================================="
echo "2/5 Testing SideKick branding & drbl-ocs.conf"
echo "=================================================="
(
  set +u
  ocsroot="/home/partimag"
  ask_and_load_lang_set() {
    msg_nchc_free_software_labs="NCHC Free Software Labs, Taiwan"
    msg_nchc_title="NCHC Free Software Labs, Taiwan"
    msg_nchc_clonezilla="Clonezilla"
    msg_start_clonezilla="Start Clonezilla"
    msg_clonezilla_live_lite_server="Clonezilla live Lite server"
    msg_stay_in_this_console_1="Run 'sudo clonezilla' to restart Clonezilla live"
  }

  . "$REPO_ROOT/conf/drbl-ocs.conf"
  [ "$SIDEKICK_BRAND_NAME" = "SideKick" ]
  [ "$SIDEKICK_BACKTITLE" = "SideKick" ]
  [ "$sidekick_web_enable" = "yes" ]
  [ "$sidekick_web_port" = "8080" ]

  . "$REPO_ROOT/scripts/sbin/ocs-functions"
  # Sourcing twice must not recurse infinitely
  . "$REPO_ROOT/scripts/sbin/ocs-functions"

  ask_and_load_lang_set en_US.UTF-8

  [ "$msg_nchc_free_software_labs" = "SideKick" ]
  [ "$msg_nchc_title" = "SideKick" ]
  [ "$msg_nchc_clonezilla" = "SideKick" ]
  [ "$msg_start_clonezilla" = "Start SideKick" ]
  [ "$msg_clonezilla_live_lite_server" = "SideKick Lite server" ]
  [ "$msg_stay_in_this_console_1" = "Run 'sudo clonezilla' to restart SideKick" ]
  [ "$clonezilla_client_menu_label_prefix" = "SideKick" ]
)
grep -q '"Start_SideKick"' scripts/sbin/ocs-functions
grep -q 'OUTPUT_TITLE_DEF="SideKick"' sbin/ocs-live-boot-menu
grep -q '"SideKick Lite Server"' sbin/ocs-live-feed-img
echo "PASS: Branding wrapper, config values, and hardcoded SideKick titles verified."

echo "=================================================="
echo "3/5 Testing GRUB & Syslinux bootloader rebranding"
echo "=================================================="
cat <<'EOF' > "$TMP_DIR/grub.cfg"
menuentry "Clonezilla live (VGA 800x600)" --id live-default {
  linux /live/vmlinuz boot=live ocs_live_run="ocs-live-general"
}
submenu 'Other modes of Clonezilla live' {
  menuentry --hotkey=K "Clonezilla live (KMS)"{
    linux /live/vmlinuz boot=live
  }
}
EOF

BRAND="SideKick" perl -pi -e '
  if (/^(\s*(?:menuentry|submenu)\b[^"'\''\n]*(["'\'']))([^"'\'']+)(\2.*)$/) {
    my ($pre, $q, $title, $post) = ($1, $2, $3, $4);
    $title =~ s/Clonezilla [Ll]ive/$ENV{BRAND}/g;
    $title =~ s/Clonezilla/$ENV{BRAND}/g;
    $_ = $pre . $title . $post . "\n";
  }
' "$TMP_DIR/grub.cfg"

grep -q 'menuentry "SideKick (VGA 800x600)" --id live-default {' "$TMP_DIR/grub.cfg"
grep -q "submenu 'Other modes of SideKick' {" "$TMP_DIR/grub.cfg"
grep -q 'menuentry --hotkey=K "SideKick (KMS)"{' "$TMP_DIR/grub.cfg"
grep -q 'linux /live/vmlinuz boot=live ocs_live_run="ocs-live-general"' "$TMP_DIR/grub.cfg"

cat <<'EOF' > "$TMP_DIR/syslinux.cfg"
MENU TITLE clonezilla.org, clonezilla.nchc.org.tw
say Clonezilla, the OpenSource Clone System.
say NCHC Free Software Labs, Taiwan.
label Clonezilla live
  MENU LABEL Clonezilla live (VGA 800x600)
  kernel /live/vmlinuz
  append initrd=/live/initrd.img boot=live
  TEXT HELP
  * Clonezilla live version: 3.2.0
  * Disclaimer: Clonezilla comes with ABSOLUTELY NO WARRANTY
  ENDTEXT
EOF

BRAND="SideKick" perl -pi -e '
  if (/^(\s*MENU TITLE\s+).*$/) {
    $_ = $1 . $ENV{BRAND} . "\n";
  } elsif (/^\s*(MENU LABEL|MENU BEGIN)\s+/) {
    s/Clonezilla [Ll]ive/$ENV{BRAND}/g;
    s/Clonezilla/$ENV{BRAND}/g;
  } elsif (/^\s*say\s+/) {
    s/Clonezilla, the OpenSource Clone System\./$ENV{BRAND} (based on Clonezilla)./g;
    s/NCHC Free Software Labs, Taiwan\./$ENV{BRAND}/g;
    s/clonezilla\.org[^\r\n]*/$ENV{BRAND}/g;
  } elsif (/^\s*TEXT HELP\b/ .. /^\s*ENDTEXT\b/) {
    s/Clonezilla [Ll]ive/$ENV{BRAND}/g;
    s/Disclaimer:\s*Clonezilla/Disclaimer: $ENV{BRAND}/g;
  }
' "$TMP_DIR/syslinux.cfg"

grep -q '^MENU TITLE SideKick$' "$TMP_DIR/syslinux.cfg"
grep -q 'MENU LABEL SideKick (VGA 800x600)' "$TMP_DIR/syslinux.cfg"
grep -q 'say SideKick (based on Clonezilla).' "$TMP_DIR/syslinux.cfg"
grep -q 'append initrd=/live/initrd.img boot=live' "$TMP_DIR/syslinux.cfg"
echo "PASS: GRUB and Syslinux rebrand transforms verified."

to_py_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  else
    echo "$1"
  fi
}

echo "=================================================="
echo "4/5 Testing sidekick-web parsers with fixtures"
echo "=================================================="
SIDEKICK_WEB_PATH="$(to_py_path "$REPO_ROOT/sbin/sidekick-web")"
FIXTURE_DIR="$TMP_DIR/fixtures"
mkdir -p "$FIXTURE_DIR"
FIXTURE_DIR_PY="$(to_py_path "$FIXTURE_DIR")"

"$PYTHON_BIN" -B - "$SIDEKICK_WEB_PATH" "$FIXTURE_DIR_PY" <<'PYEOF'
import importlib.machinery
import importlib.util
import pathlib
import sys

web_path = sys.argv[1]
fix_dir = pathlib.Path(sys.argv[2])

loader = importlib.machinery.SourceFileLoader("sidekick_web", web_path)
spec = importlib.util.spec_from_loader("sidekick_web", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

# Create realistic Clonezilla Lite Server fixture files
conf_file = fix_dir / "ocs-client-run.conf"
conf_file.write_text(
    'pseudo_img="img-wo-fs.tar.xz"\n'
    'img_prefix="win11-office-2026"\n'
    'ocs_sr_opt="--ocsroot /tmp/ --batch -scr bt_restoredisk"\n'
    'ocs_restore_dev="nvme0n1"\n',
    encoding="utf-8",
)

leases_file = fix_dir / "dnsmasq.leases"
leases_file.write_text(
    "1735000001 00:11:22:33:44:01 192.168.169.11 PC-01 *\n"
    "1735000002 00:11:22:33:44:02 192.168.169.12 PC-02 *\n"
    "1735000003 00:11:22:33:44:03 192.168.169.13 PC-03 *\n"
    "1735000004 00:11:22:33:44:04 192.168.169.14 PC-04 *\n"
    "1735000005 00:11:22:33:44:05 192.168.169.15 PC-05 *\n",
    encoding="utf-8",
)

http_log = fix_dir / "access.log"
http_log.write_text(
    '192.168.169.12 - - [23/Dec/2026:18:10:01 +0000] "GET /Clonezilla-live-filesystem.squashfs HTTP/1.1" 200 1000\n'
    '192.168.169.13 - - [23/Dec/2026:18:11:02 +0000] "GET /ocs-client-run.conf HTTP/1.1" 200 180\n'
    '192.168.169.14 - - [23/Dec/2026:18:11:05 +0000] "GET /img-wo-fs.tar.xz HTTP/1.1" 200 900\n',
    encoding="utf-8",
)

jobs_log = fix_dir / "clonezilla-jobs.log"
jobs_log.write_text(
    "2026-1223-1815, Start clonezilla logging.\n"
    "2026-1223-1820, client 192.168.169.14 (00:11:22:33:44:04) finished restoring. Stats: /dev/nvme0n1p1 success 4.2 mins;\n"
    "2026-1223-1821, client 192.168.169.15 (00:11:22:33:44:05) finished restoring. Stats: /dev/nvme0n1p1 failed disk error;\n",
    encoding="utf-8",
)

mod.CLIENT_CONF = str(conf_file)
mod.LEASE_PATHS = (str(leases_file),)
mod.LOG_FILES = dict(mod.LOG_FILES)
mod.LOG_FILES["http"] = ("HTTP Access", str(http_log))
mod.LOG_FILES["jobs"] = ("Client Jobs", str(jobs_log))

job = mod.get_job_info("")
assert job["image"] == "win11-office-2026", job
assert job["target"] == "nvme0n1", job
assert job["mode"] == "bittorrent", job

rows = {r["ip"]: r for r in mod.get_clients()}
assert len(rows) == 5, rows
assert rows["192.168.169.11"]["status"] == "leased", rows["192.168.169.11"]
assert rows["192.168.169.12"]["status"] == "booting", rows["192.168.169.12"]
assert rows["192.168.169.13"]["status"] == "cloning", rows["192.168.169.13"]
assert rows["192.168.169.14"]["status"] == "done", rows["192.168.169.14"]
assert rows["192.168.169.15"]["status"] == "failed", rows["192.168.169.15"]
print("PASS: All 5 client lifecycle states and job metadata parsed accurately.")
PYEOF

echo "=================================================="
echo "5/5 Testing sidekick-web live HTTP endpoints & shutdown"
echo "=================================================="
PID_FILE="$(to_py_path "$TMP_DIR/sidekick-web.pid")"
"$PYTHON_BIN" -B - "$SIDEKICK_WEB_PATH" "$PID_FILE" <<'PYEOF'
import json
import pathlib
import platform
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

web_path = sys.argv[1]
pid_file = pathlib.Path(sys.argv[2])

# Pick an available ephemeral port
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]

proc = subprocess.Popen(
    [
        sys.executable, "-B", web_path,
        "--host", "127.0.0.1",
        "--port", str(port),
        "--server-ip", "10.10.20.1",
        "--mode", "multicast",
        "--pidfile", str(pid_file),
    ],
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)

try:
    base = f"http://127.0.0.1:{port}"
    # Wait up to 5s for server to bind
    ready = False
    for _ in range(25):
        try:
            with urllib.request.urlopen(f"{base}/api/status", timeout=1) as r:
                if r.status == 200:
                    ready = True
                    break
        except Exception:
            time.sleep(0.2)
    assert ready, "sidekick-web failed to start listening in time"
    assert pid_file.is_file() and pid_file.read_text().strip() == str(proc.pid)

    with urllib.request.urlopen(f"{base}/", timeout=5) as r:
        html = r.read().decode("utf-8")
        assert r.status == 200
        assert "SideKick Lite Server" in html
        assert "border-radius: 0" in html

    with urllib.request.urlopen(f"{base}/api/status", timeout=5) as r:
        data = json.loads(r.read().decode("utf-8"))
        assert data["server_ip"] == "10.10.20.1"
        assert data["job"]["mode"] == "multicast"
        assert "mem_used_mb" in data["system"] and "uptime_sec" in data["system"]
        if platform.system() == "Linux":
            assert data["system"]["mem_total_mb"] > 0, data["system"]
            assert data["system"]["uptime_sec"] > 0, data["system"]

    for src in ("jobs", "udp", "ezio", "feed", "http"):
        with urllib.request.urlopen(f"{base}/api/logs?source={src}", timeout=5) as r:
            lg = json.loads(r.read().decode("utf-8"))
            assert lg["source"] == src and isinstance(lg["lines"], list)

    with urllib.request.urlopen(f"{base}/api/logs/download?source=all", timeout=5) as r:
        cd = r.headers.get("Content-Disposition", "")
        assert r.status == 200 and "attachment" in cd
        body = r.read().decode("utf-8")
        assert "UDP Sender" in body and "Ezio Seeder" in body

    try:
        urllib.request.urlopen(f"{base}/does-not-exist", timeout=5)
        raise AssertionError("Expected 404 for unknown path")
    except urllib.error.HTTPError as e:
        assert e.code == 404

    print("PASS: Live HTTP server endpoints, headers, and 404 handling verified.")
finally:
    proc.terminate()
    proc.wait(timeout=5)
PYEOF

echo "=================================================="
echo "ALL SIDEKICK TESTS PASSED!"
echo "=================================================="
