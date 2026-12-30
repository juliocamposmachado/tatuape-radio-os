#!/usr/bin/env bash
# Tatuapé Radio OS 0.1 — protótipo ISO live (amd64)
# Base: Debian trixie mínimo + camada de transmissão da Rádio Tatuapé FM.
# NÃO instala nada em disco: a ISO é live, para VM ou pendrive de teste.
set -euo pipefail

VERSION="0.1"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Caminhos sobrescrevíveis por ambiente. O build precisa rodar como root
# (debootstrap/chroot/mounts) numa máquina Debian/Ubuntu amd64.
WORK="${TATUAPE_BUILD_DIR:-$PROJECT_DIR/build/v$VERSION}"
CHROOT="$WORK/chroot"
ISO_STAGE="$WORK/iso"
OUT_DIR="${TATUAPE_OUT_DIR:-$PROJECT_DIR/dist}"
ISO_NAME="Tatuape-Radio-OS-$VERSION-prototipo-amd64.iso"
ISO_OUT="$OUT_DIR/$ISO_NAME"
DEBIAN_SUITE="trixie"
DEBIAN_MIRROR="http://deb.debian.org/debian"

log() { printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }

mkdir -p "$WORK" "$OUT_DIR"

# ---------------------------------------------------------------- ferramentas
log "1/7 Ferramentas do host"
need_tools=0
for c in mksquashfs xorriso grub-mkrescue mkfs.vfat mcopy debootstrap; do
  command -v "$c" >/dev/null 2>&1 || need_tools=1
done
# a arte do passo 5/7 é gerada no host com PIL + fonte DejaVu; sem eles o
# build quebra no meio (foi o que derrubou o run 52684882343 no GitHub)
python3 -c 'from PIL import Image' >/dev/null 2>&1 || need_tools=1
[ -f /usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf ] || need_tools=1
[ -f /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf ] || need_tools=1
if [ "$need_tools" = 1 ]; then
  export DEBIAN_FRONTEND=noninteractive
  # listas do host já existem; update completo aqui só atrasa (fontes extras)
  apt-get install -y -qq --no-install-recommends \
    -o Acquire::http::Timeout=20 -o Acquire::https::Timeout=20 -o Acquire::Retries=3 \
    squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin grub-common \
    mtools dosfstools debootstrap ca-certificates \
    python3-pil fonts-dejavu-core >/dev/null \
  || { apt-get update -qq && apt-get install -y -qq --no-install-recommends \
    squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin grub-common \
    mtools dosfstools debootstrap ca-certificates \
    python3-pil fonts-dejavu-core >/dev/null; }
fi
for c in mksquashfs xorriso grub-mkrescue debootstrap; do command -v "$c"; done

# ---------------------------------------------------------------- base Debian
log "2/7 Base Debian $DEBIAN_SUITE (debootstrap)"
if [ ! -f "$CHROOT/etc/os-release" ]; then
  mkdir -p "$CHROOT"
  debootstrap --arch=amd64 --variant=minbase \
    --components=main,contrib,non-free,non-free-firmware \
    "$DEBIAN_SUITE" "$CHROOT" "$DEBIAN_MIRROR"
else
  log "chroot já existe, reaproveitando"
fi

cat > "$CHROOT/etc/apt/sources.list" <<EOF
deb $DEBIAN_MIRROR $DEBIAN_SUITE main contrib non-free non-free-firmware
deb $DEBIAN_MIRROR $DEBIAN_SUITE-updates main contrib non-free non-free-firmware
deb http://deb.debian.org/debian-security $DEBIAN_SUITE-security main contrib non-free non-free-firmware
EOF
cp -f /etc/resolv.conf "$CHROOT/etc/resolv.conf" || true
printf '#!/bin/sh\nexit 101\n' > "$CHROOT/usr/sbin/policy-rc.d"
chmod +x "$CHROOT/usr/sbin/policy-rc.d"

cleanup_mounts() {
  for m in dev/pts dev/null dev/zero dev/full dev/random dev/urandom dev/tty \
           dev sys proc run; do
    mountpoint -q "$CHROOT/$m" 2>/dev/null && umount -lf "$CHROOT/$m" || true
  done
}
trap cleanup_mounts EXIT
mount --bind /proc "$CHROOT/proc" || true
mount --bind /sys "$CHROOT/sys" || true
# bind do /dev inteiro é recusado neste ambiente; dispositivos um a um funcionam
for d in null zero full random urandom tty; do
  [ -e "$CHROOT/dev/$d" ] || touch "$CHROOT/dev/$d"
  mount --bind "/dev/$d" "$CHROOT/dev/$d" || true
done
mount -t devpts devpts "$CHROOT/dev/pts" 2>/dev/null \
  || mount --bind /dev/pts "$CHROOT/dev/pts" || true
mount -t tmpfs tmpfs "$CHROOT/run" || true

# ---------------------------------------------------------------- pacotes
log "3/7 Pacotes (kernel, Mixxx, Icecast, Liquidsoap, desktop leve)"
PACKAGES=(
  linux-image-amd64
  firmware-linux-free firmware-misc-nonfree firmware-iwlwifi
  firmware-realtek firmware-atheros firmware-brcm80211
  intel-microcode amd64-microcode
  live-boot systemd-sysv dbus
  locales console-setup keyboard-configuration tzdata sudo
  network-manager wpasupplicant wireless-regdb rfkill bluez
  openssh-server ca-certificates curl wget
  pipewire pipewire-alsa pipewire-pulse wireplumber alsa-utils
  alsa-topology-conf alsa-ucm-conf rtkit
  mixxx icecast2 liquidsoap ffmpeg
  lightdm lightdm-gtk-greeter openbox obconf tint2 pcmanfm lxterminal feh
  network-manager-gnome xorg xserver-xorg-video-all xserver-xorg-input-all
  x11-xserver-utils xdg-user-dirs firefox-esr
  fonts-dejavu-core adwaita-icon-theme hicolor-icon-theme
  desktop-file-utils shared-mime-info
  python3 iproute2 iputils-ping procps psmisc htop nano less jq
  nftables systemd-zram-generator usbutils pciutils unzip zip
  grub-efi-amd64-signed shim-signed efibootmgr
)
# O proxy deste ambiente recusa o apt de dentro do chroot; quem baixa é o apt
# do host (listas Debian separadas, status do chroot), e o chroot só instala.
mkdir -p "$WORK/apt-lists/partial" "$WORK/apt-cache/archives/partial" \
         "$CHROOT/var/cache/apt/archives/partial"
cp "$CHROOT/etc/apt/sources.list" "$WORK/debian.list"
rm -f "$CHROOT/etc/apt/apt.conf.d/80build-proxy"
HOST_APT=(
  apt-get
  -o Dir::State::lists="$WORK/apt-lists"
  -o Dir::State::status="$CHROOT/var/lib/dpkg/status"
  -o Dir::Cache="$WORK/apt-cache"
  -o Dir::Cache::archives="$CHROOT/var/cache/apt/archives"
  -o Dir::Etc::sourcelist="$WORK/debian.list"
  -o Dir::Etc::sourceparts=-
  -o Dir::Etc::trusted="$CHROOT/usr/share/keyrings/debian-archive-keyring.gpg"
  -o APT::Sandbox::User=root
  -o APT::Architecture=amd64
)
if chroot "$CHROOT" dpkg -s mixxx icecast2 liquidsoap linux-image-amd64 \
     >/dev/null 2>&1 && ls "$CHROOT"/boot/vmlinuz-* >/dev/null 2>&1; then
  log "pacotes já instalados no chroot, pulando download/instalação"
else
  "${HOST_APT[@]}" update -qq
  # listas também dentro do chroot, para a resolução local bater com o download
  cp -a "$WORK/apt-lists/." "$CHROOT/var/lib/apt/lists/"
  "${HOST_APT[@]}" install -y -qq --no-install-recommends --download-only \
    "${PACKAGES[@]}"
  chroot "$CHROOT" /usr/bin/env DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 \
    apt-get -o APT::Sandbox::User=root install -y -qq --no-install-recommends \
    --no-download "${PACKAGES[@]}"
fi
chroot "$CHROOT" apt-get clean
rm -rf "$CHROOT/var/lib/apt/lists/"* "$CHROOT/var/cache/apt/archives/"*.deb

# ---------------------------------------------------------------- identidade
log "4/7 Identidade, usuário, idioma e serviços da rádio"
R="$CHROOT"
mkdir -p "$R/etc/systemd/journald.conf.d" "$R/etc/systemd/system" \
  "$R/etc/ssh/sshd_config.d" "$R/etc/lightdm/lightdm.conf.d" \
  "$R/etc/sysctl.d" "$R/etc/security/limits.d" \
  "$R/opt/tatuape-radio" "$R/srv/radio/grade" "$R/srv/radio/vinhetas" \
  "$R/usr/share/backgrounds" "$R/usr/share/doc/tatuape-radio-os" \
  "$R/home/radio/.config/openbox" "$R/home/radio/Desktop" \
  "$R/home/radio/Musicas" "$R/var/log/icecast2" "$R/var/log/tatuape-radio"

cat > "$R/usr/lib/os-release" <<EOF
PRETTY_NAME="Tatuapé Radio OS $VERSION (protótipo)"
NAME="Tatuapé Radio OS"
VERSION_ID="$VERSION"
VERSION="$VERSION (protótipo de teste)"
ID=tatuape-radio-os
ID_LIKE=debian
HOME_URL="https://juliocamposmachado.github.io/radio-tatuape-fm-site/"
SUPPORT_URL="https://juliocamposmachado.github.io/radio-tatuape-fm-site/"
BUG_REPORT_URL="https://juliocamposmachado.github.io/radio-tatuape-fm-site/"
EOF
cp --remove-destination "$R/usr/lib/os-release" "$R/etc/os-release"
echo "tatuape-radio" > "$R/etc/hostname"
cat > "$R/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 tatuape-radio
::1 localhost ip6-localhost ip6-loopback
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
EOF
cat > "$R/etc/motd" <<'EOF'

  TATUAPÉ RADIO OS 0.1 — protótipo de teste (live, sem instalar)
  Rádio Tatuapé FM · Like Look Solutions

  Stream local : http://127.0.0.1:8000/tatuape.mp3
  Painel       : http://127.0.0.1:8080/
  Grade        : /srv/radio/grade
  Usuário      : radio   Senha do protótipo: tatuape

  ATENÇÃO: senhas de protótipo. Trocar antes de qualquer uso real.

EOF
printf 'Tatuapé Radio OS %s (protótipo) \\n \\l\n\n' "$VERSION" > "$R/etc/issue"
cp "$R/etc/issue" "$R/etc/issue.net"
sed -i 's/^# *pt_BR.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/; s/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$R/etc/locale.gen"
echo 'LANG=pt_BR.UTF-8' > "$R/etc/default/locale"
echo 'America/Sao_Paulo' > "$R/etc/timezone"
ln -sf /usr/share/zoneinfo/America/Sao_Paulo "$R/etc/localtime"
cat > "$R/etc/default/keyboard" <<'EOF'
XKBMODEL="abnt2"
XKBLAYOUT="br"
XKBVARIANT="abnt2"
XKBOPTIONS=""
BACKSPACE="guess"
EOF
cat > "$R/etc/vconsole.conf" <<'EOF'
KEYMAP=br-abnt2
FONT=Lat2-Terminus16
EOF
cat > "$R/etc/systemd/journald.conf.d/tatuape.conf" <<'EOF'
[Journal]
Compress=yes
SystemMaxUse=200M
RuntimeMaxUse=100M
MaxRetentionSec=7day
EOF
cat > "$R/etc/sysctl.d/99-tatuape-radio.conf" <<'EOF'
vm.swappiness=10
fs.inotify.max_user_watches=524288
net.core.rmem_max=8388608
net.core.wmem_max=8388608
EOF
cat > "$R/etc/security/limits.d/audio.conf" <<'EOF'
@audio   -  rtprio     95
@audio   -  memlock    unlimited
@audio   -  nice       -10
EOF
cat > "$R/etc/systemd/zram-generator.conf" <<'EOF'
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
EOF
cat > "$R/etc/ssh/sshd_config.d/tatuape.conf" <<'EOF'
PermitRootLogin no
PasswordAuthentication yes
AllowUsers radio
EOF
cat > "$R/etc/lightdm/lightdm.conf.d/tatuape.conf" <<'EOF'
[Seat:*]
autologin-user=radio
autologin-session=openbox
user-session=openbox
greeter-session=lightdm-gtk-greeter
EOF
mkdir -p "$R/etc/lightdm"
cat > "$R/etc/lightdm/lightdm-gtk-greeter.conf" <<'EOF'
[greeter]
background=/usr/share/backgrounds/tatuape-radio-os.png
theme-name=Adwaita-dark
icon-theme-name=Adwaita
font-name=DejaVu Sans 11
EOF
cat > "$R/etc/nftables.conf" <<'EOF'
#!/usr/sbin/nft -f
flush ruleset
table inet filter {
  chain input {
    type filter hook input priority 0; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    ip protocol icmp accept
    ip6 nexthdr icmpv6 accept
    tcp dport { 22, 8000, 8080 } accept
  }
  chain forward { type filter hook forward priority 0; policy drop; }
  chain output { type filter hook output priority 0; policy accept; }
}
EOF

# ---------------------------------------------------------------- Icecast
cat > "$R/etc/icecast2/icecast.xml" <<'EOF'
<icecast>
  <location>São Paulo, Brasil</location>
  <admin>radio@tatuape-radio.local</admin>
  <limits>
    <clients>500</clients>
    <sources>4</sources>
    <queue-size>524288</queue-size>
    <client-timeout>30</client-timeout>
    <header-timeout>15</header-timeout>
    <source-timeout>10</source-timeout>
    <burst-on-connect>1</burst-on-connect>
    <burst-size>65536</burst-size>
  </limits>
  <authentication>
    <source-password>tatuape-source</source-password>
    <relay-password>tatuape-relay</relay-password>
    <admin-user>admin</admin-user>
    <admin-password>tatuape-admin</admin-password>
  </authentication>
  <hostname>tatuape-radio.local</hostname>
  <listen-socket><port>8000</port></listen-socket>
  <mount>
    <mount-name>/tatuape.mp3</mount-name>
    <stream-name>Rádio Tatuapé FM</stream-name>
    <stream-description>Rock clássico, 24 horas, sem parar</stream-description>
    <stream-genre>Classic Rock</stream-genre>
    <bitrate>128</bitrate>
    <type>audio/mpeg</type>
    <public>0</public>
  </mount>
  <alias source="/estudio.mp3" dest="/tatuape.mp3"/>
  <fileserve>1</fileserve>
  <paths>
    <basedir>/usr/share/icecast2</basedir>
    <logdir>/var/log/icecast2</logdir>
    <webroot>/usr/share/icecast2/web</webroot>
    <adminroot>/usr/share/icecast2/admin</adminroot>
    <pidfile>/run/icecast2/icecast.pid</pidfile>
    <alias source="/" dest="/status.xsl"/>
  </paths>
  <logging>
    <accesslog>access.log</accesslog>
    <errorlog>error.log</errorlog>
    <loglevel>2</loglevel>
    <logsize>10000</logsize>
  </logging>
  <security>
    <chroot>0</chroot>
    <changeowner>
      <user>icecast2</user>
      <group>icecast</group>
    </changeowner>
  </security>
</icecast>
EOF

# ---------------------------------------------------------------- Liquidsoap
# Liquidsoap é o mestre: Mixxx entra ao vivo pelo harbor (127.0.0.1:8001/mixxx);
# sem Mixxx, a grade assume. Nunca silêncio.
cat > "$R/opt/tatuape-radio/radio.liq" <<'EOF'
#!/usr/bin/liquidsoap
# Tatuapé Radio OS — motor de transmissão (protótipo 0.1)
settings.log.stdout := true
settings.log.file := false
settings.log.level := 3
settings.harbor.bind_addrs := ["127.0.0.1"]
settings.server.telnet := true
settings.server.telnet.bind_addr := "127.0.0.1"
settings.server.telnet.port := 1234

emergencia = single("/srv/radio/emergencia.mp3")
grade = playlist(id="grade", mode="randomize", reload_mode="watch",
                 "/srv/radio/grade")
ao_vivo = input.harbor(id="mixxx_ao_vivo", "mixxx",
                       port=8001, password="tatuape-live")

radio = fallback(id="tatuape", track_sensitive=false,
                 [ao_vivo, grade, emergencia])
radio = mksafe(radio)

output.icecast(%mp3(bitrate=128, samplerate=44100, stereo=true),
  id="tatuape_mp3",
  host="127.0.0.1", port=8000, password="tatuape-source",
  mount="tatuape.mp3",
  name="Rádio Tatuapé FM",
  description="Rock clássico, 24 horas, sem parar",
  genre="Classic Rock",
  url="https://juliocamposmachado.github.io/radio-tatuape-fm-site/",
  public=false,
  radio)
EOF
chmod 640 "$R/opt/tatuape-radio/radio.liq"

# ---------------------------------------------------------------- painel
cat > "$R/opt/tatuape-radio/painel.py" <<'PYEOF'
#!/usr/bin/env python3
"""Painel de estado do Tatuapé Radio OS (somente leitura, protótipo 0.1)."""
import json, os, shutil, subprocess, time, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

START = time.time()

def svc(name):
    try:
        return subprocess.run(["systemctl", "is-active", name],
                              capture_output=True, text=True, timeout=3).stdout.strip()
    except Exception:
        return "desconhecido"

def icecast():
    try:
        with urllib.request.urlopen("http://127.0.0.1:8000/status-json.xsl", timeout=3) as r:
            data = json.load(r)
        src = data.get("icestats", {}).get("source")
        if isinstance(src, dict):
            src = [src]
        return src or []
    except Exception:
        return []

def status():
    mounts = []
    for s in icecast():
        mounts.append({
            "mount": s.get("listenurl", "").rsplit("/", 1)[-1],
            "ouvintes": s.get("listeners", 0),
            "titulo": s.get("title") or s.get("server_name") or "",
            "bitrate": s.get("bitrate") or s.get("audio_bitrate") or "",
        })
    mem = {}
    try:
        for line in open("/proc/meminfo"):
            k, v = line.split(":", 1)
            mem[k] = int(v.split()[0]) // 1024
    except Exception:
        pass
    disk = shutil.disk_usage("/")
    return {
        "sistema": "Tatuapé Radio OS 0.1 (protótipo)",
        "uptime_s": int(time.time() - START),
        "servicos": {n: svc(n) for n in
                     ["tatuape-icecast", "tatuape-liquidsoap", "tatuape-painel", "NetworkManager"]},
        "mounts": mounts,
        "memoria_mb": {"total": mem.get("MemTotal"), "livre": mem.get("MemAvailable")},
        "disco_gb_livre": round(disk.free / 1e9, 1),
        "grade_arquivos": len([f for f in os.listdir("/srv/radio/grade")
                               if f.lower().endswith((".mp3", ".ogg", ".flac", ".wav", ".m4a"))]) if os.path.isdir("/srv/radio/grade") else 0,
    }

PAGE = """<!doctype html><html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Tatuapé Radio OS — Painel</title>
<style>body{background:#111;color:#eee;font-family:DejaVu Sans,sans-serif;margin:0;padding:24px}
h1{color:#ff7a1a;margin:0 0 4px}.sub{color:#aaa;margin-bottom:20px}
.card{background:#1c1c1c;border:1px solid #333;border-radius:12px;padding:16px;margin:12px 0}
.ok{color:#4ade80}.bad{color:#f87171}a{color:#ffb26b}code{background:#000;padding:2px 6px;border-radius:4px}
table{border-collapse:collapse}td{padding:4px 14px 4px 0}</style></head><body>
<h1>📻 Tatuapé Radio OS</h1><div class="sub">Painel do protótipo 0.1 — somente leitura</div>
<div class="card" id="st">Carregando…</div>
<div class="card"><b>Ouvir:</b> <a href="http://127.0.0.1:8000/tatuape.mp3">/tatuape.mp3</a>
· <a href="http://127.0.0.1:8000/estudio.mp3">/estudio.mp3</a></div>
<div class="card"><b>Mixxx ao vivo</b> (Preferências → Live Broadcasting):<br>
Tipo <code>Icecast 2</code> · Host <code>127.0.0.1</code> · Porta <code>8001</code> ·
Mount <code>/mixxx</code> · Login <code>source</code> · Senha <code>tatuape-live</code><br>
Sem o Mixxx, a grade de <code>/srv/radio/grade</code> toca sozinha.</div>
<script>
async function upd(){try{const d=await(await fetch('/api/status')).json();
let h='<table>';
for(const[k,v]of Object.entries(d.servicos))h+=`<tr><td>${k}</td><td class="${v=='active'?'ok':'bad'}">${v}</td></tr>`;
h+='</table>';
for(const m of d.mounts)h+=`<p>🎧 <b>/${m.mount}</b> — ${m.ouvintes} ouvinte(s) · ${m.titulo||''}</p>`;
h+=`<p>Grade: ${d.grade_arquivos} arquivo(s) · RAM livre: ${d.memoria_mb.livre} MB · Disco livre: ${d.disco_gb_livre} GB</p>`;
document.getElementById('st').innerHTML=h;}catch(e){document.getElementById('st').textContent='Sem resposta do painel.'}}
upd();setInterval(upd,5000);
</script></body></html>"""

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def do_GET(self):
        if self.path == "/api/status":
            body = json.dumps(status(), ensure_ascii=False).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
        elif self.path in ("/", "/index.html"):
            body = PAGE.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
        else:
            self.send_response(404); body = b"nao encontrado"
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()
PYEOF
chmod +x "$R/opt/tatuape-radio/painel.py"

# ---------------------------------------------------------------- watchdog
cat > "$R/opt/tatuape-radio/watchdog.sh" <<'EOF'
#!/bin/sh
# Vigia do stream: prova de som real, não só processo aberto.
# Se o mount sumir ou não vier byte, reinicia Liquidsoap (e Icecast se preciso).
set -u
# carência de inicialização: Liquidsoap pode levar minutos em máquina lenta;
# reiniciar durante a subida só atrasa o stream. Vale a idade do serviço,
# não a do boot, para não entrar em ciclo de reinício.
UP=$(cut -d. -f1 /proc/uptime)
ENTER_US=$(systemctl show tatuape-liquidsoap \
  -p ActiveEnterTimestampMonotonic --value 2>/dev/null || echo 0)
ENTER_S=$(( ${ENTER_US:-0} / 1000000 ))
[ $(( ${UP:-0} - ENTER_S )) -lt 240 ] && exit 0
STATE=/run/tatuape-watchdog.last
NOW=$(date +%s)
LAST=$(cat "$STATE" 2>/dev/null || echo 0)
# no máximo um reinício a cada 120 s, para não entrar em laço
if [ $((NOW - LAST)) -lt 120 ]; then exit 0; fi

ok=0
if curl -fsS --max-time 5 http://127.0.0.1:8000/status-json.xsl 2>/dev/null \
     | grep -q 'tatuape.mp3'; then
  bytes=$(curl -s --max-time 6 -o /dev/null -w '%{size_download}' \
            http://127.0.0.1:8000/tatuape.mp3 2>/dev/null || echo 0)
  [ "${bytes:-0}" -gt 8192 ] && ok=1
fi
[ "$ok" = 1 ] && exit 0

echo "$NOW" > "$STATE"
logger -t tatuape-watchdog "stream sem som real; reiniciando motor de transmissão"
if ! systemctl is-active --quiet tatuape-icecast; then
  systemctl restart tatuape-icecast || true
  sleep 3
fi
systemctl restart tatuape-liquidsoap || true
EOF
chmod +x "$R/opt/tatuape-radio/watchdog.sh"

# ---------------------------------------------------------------- serviços
cat > "$R/etc/systemd/system/tatuape-icecast.service" <<'EOF'
[Unit]
Description=Tatuapé Radio OS — Icecast (servidor de streaming)
After=network.target
Wants=network.target

[Service]
Type=simple
ExecStartPre=/usr/bin/install -d -o icecast2 -g icecast /run/icecast2 /var/log/icecast2
ExecStart=/usr/bin/icecast2 -c /etc/icecast2/icecast.xml
Restart=always
RestartSec=3
Nice=-5
CPUWeight=1000
LimitNOFILE=8192

[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/system/tatuape-liquidsoap.service" <<'EOF'
[Unit]
Description=Tatuapé Radio OS — Liquidsoap (grade + Mixxx ao vivo, nunca silêncio)
After=tatuape-icecast.service network.target
Wants=tatuape-icecast.service

[Service]
Type=simple
User=radio
Group=audio
ExecStart=/usr/bin/liquidsoap /opt/tatuape-radio/radio.liq
Restart=always
RestartSec=3
Nice=-5
CPUWeight=1000
LimitRTPRIO=95
LimitMEMLOCK=infinity
LimitNOFILE=8192

[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/system/tatuape-painel.service" <<'EOF'
[Unit]
Description=Tatuapé Radio OS — painel de estado (porta 8080)
After=network.target tatuape-icecast.service

[Service]
Type=simple
User=radio
ExecStart=/usr/bin/python3 /opt/tatuape-radio/painel.py
Restart=always
RestartSec=3
Nice=5
CPUWeight=100

[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/system/tatuape-watchdog.service" <<'EOF'
[Unit]
Description=Tatuapé Radio OS — vigia do stream (prova de som real)
After=tatuape-liquidsoap.service

[Service]
Type=oneshot
ExecStart=/opt/tatuape-radio/watchdog.sh
EOF
cat > "$R/etc/systemd/system/tatuape-watchdog.timer" <<'EOF'
[Unit]
Description=Tatuapé Radio OS — vigia do stream a cada 30 s

[Timer]
OnBootSec=240s
OnUnitActiveSec=30s
AccuracySec=5s

[Install]
WantedBy=timers.target
EOF
cat > "$R/etc/systemd/system/tatuape-primeiro-boot.service" <<'EOF'
[Unit]
Description=Tatuapé Radio OS — preparação do primeiro boot
Before=ssh.service tatuape-icecast.service
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'ssh-keygen -A >/dev/null 2>&1 || true; install -d -o radio -g audio /srv/radio/grade /srv/radio/vinhetas; echo "TATUAPE-RADIO-OS-PRonto" > /dev/console || true'

[Install]
WantedBy=multi-user.target
EOF
# marcador de boot legível no console/serial (prova de teste em VM)
sed -i 's/TATUAPE-RADIO-OS-PRonto/TATUAPE-RADIO-OS-PRONTO/' \
  "$R/etc/systemd/system/tatuape-primeiro-boot.service"

# Mixxx sem diálogo de áudio: no primeiro boot, aponta a saída Master para a
# primeira placa ALSA real (preferindo analógica/USB a HDMI). Se o usuário já
# configurou uma saída, não mexe.
cat > "$R/opt/tatuape-radio/configurar-audio-mixxx.py" <<'EOF'
#!/usr/bin/env python3
import os, re, subprocess
from xml.sax.saxutils import quoteattr

cfg = os.path.expanduser("~/.mixxx/soundconfig.xml")
try:
    if "<output" in open(cfg, encoding="utf-8", errors="ignore").read():
        raise SystemExit(0)
except FileNotFoundError:
    pass

try:
    aplay = subprocess.run(["aplay", "-l"], capture_output=True,
                           text=True, timeout=10).stdout
except Exception:
    raise SystemExit(0)

candidatos = []
for linha in aplay.splitlines():
    m = re.match(r"card (\d+): [^\[]*\[([^\]]+)\], device (\d+): ([^\[]+?)\s*\[", linha)
    if m:
        card, card_name, dev, dev_name = m.groups()
        nome = f"{card_name.strip()}: {dev_name.strip()}"
        candidatos.append((card, dev, nome))
if not candidatos:
    raise SystemExit(0)

def prioridade(c):
    nome = c[2].lower()
    return (1 if "hdmi" in nome else 0, 0 if ("analog" in nome or "usb" in nome) else 1)

card, dev, nome = sorted(candidatos, key=prioridade)[0]
os.makedirs(os.path.dirname(cfg), exist_ok=True)
with open(cfg, "w", encoding="utf-8") as f:
    f.write('<!DOCTYPE SoundManagerConfig>\n')
    f.write('<SoundManagerConfig api="ALSA" deck_count="4" '
            'force_network_clock="0" latency="5" samplerate="48000" '
            'sync_buffers="2">\n')
    f.write(f' <SoundDevice alsaHwDevice="hw:{card},{dev}" '
            f'deviceIndex="0" portAudioIndex="0" name={quoteattr(nome)}>\n')
    f.write('  <output index="0" channel_count="2" type="Master" channel="0"/>\n')
    f.write(' </SoundDevice>\n</SoundManagerConfig>\n')
EOF
chmod +x "$R/opt/tatuape-radio/configurar-audio-mixxx.py"

# ---------------------------------------------------------------- desktop
cat > "$R/home/radio/.config/openbox/autostart" <<'EOF'
#!/bin/sh
feh --bg-fill /usr/share/backgrounds/tatuape-radio-os.png &
tint2 &
nm-applet &
# Mixxx espera o motor de transmissão subir primeiro
(sleep 20; /opt/tatuape-radio/configurar-audio-mixxx.py; mixxx) &
EOF
chmod +x "$R/home/radio/.config/openbox/autostart"
cat > "$R/home/radio/Desktop/Painel-da-Radio.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Painel da Rádio
Comment=Estado do stream, ouvintes e serviços
Exec=firefox-esr http://127.0.0.1:8080/
Icon=applications-internet
Terminal=false
EOF
cat > "$R/home/radio/Desktop/Grade.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Grade (músicas)
Comment=Pasta que o Liquidsoap toca quando o Mixxx está fechado
Exec=pcmanfm /srv/radio/grade
Icon=folder-music
Terminal=false
EOF
cat > "$R/home/radio/Desktop/Leia-me.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Leia-me do protótipo
Exec=lxterminal -e less /usr/share/doc/tatuape-radio-os/LEIA-ME.txt
Icon=text-x-generic
Terminal=false
EOF
chmod +x "$R/home/radio/Desktop/"*.desktop

rm -f "$R/srv/radio/grade/LEIA-ME-GRADE.txt"
cat > "$R/srv/radio/LEIA-ME-GRADE.txt" <<'EOF'
Coloque aqui as músicas da grade (MP3/OGG/FLAC/WAV).
Sem o Mixxx ao vivo, o Liquidsoap toca esta pasta em ordem embaralhada.
ATENÇÃO (protótipo live): arquivos copiados nesta sessão somem ao reiniciar,
porque o sistema live roda na memória. Persistência entra na v0.2.
EOF
cat > "$R/usr/share/doc/tatuape-radio-os/LEIA-ME.txt" <<EOF
TATUAPÉ RADIO OS $VERSION — PROTÓTIPO DE TESTE (live, amd64)
Rádio Tatuapé FM · Like Look Solutions

O QUE É
Linux próprio de transmissão baseado em Debian mínimo. Esta ISO é LIVE:
roda de pendrive ou VM e NÃO instala nem apaga nada do disco.

AO LIGAR
1. Login automático do usuário "radio" (senha do protótipo: tatuape).
2. Mixxx abre sozinho na tela, com a biblioteca na grade e a saída de
   som apontada para a primeira placa real. Sem placa de som na VM, ele
   avisa "Sem Dispositivos de Saída": clique em Continuar.
3. Icecast + Liquidsoap já sobem transmitindo a grade de teste:
   http://127.0.0.1:8000/tatuape.mp3  (e /estudio.mp3, mesmo stream)
4. Painel de estado: http://127.0.0.1:8080/

MIXXX AO VIVO (quando quiser assumir o ar)
Preferências -> Live Broadcasting:
  Tipo: Icecast 2 | Host: 127.0.0.1 | Porta: 8001
  Mount: /mixxx   | Login: source | Senha: tatuape-live
Ao conectar, o Liquidsoap troca a grade pelo Mixxx. Ao desconectar,
a grade volta sozinha. Nunca silêncio.

MODOS NO MENU DE BOOT
- Estúdio: desktop + Mixxx + streaming.
- Servidor: sem tela, só streaming (multi-user).
- Recuperação: alvo de resgate do systemd.

SENHAS DO PROTÓTIPO (trocar antes de qualquer uso real)
  radio/tatuape · Icecast source: tatuape-source
  Icecast admin: admin/tatuape-admin · Mixxx ao vivo: tatuape-live

LIMITES HONESTOS DA v0.1
- Sem instalador em disco e sem persistência (sessão na memória).
- Boot UEFI sem Secure Boot assinado: em máquina real pode ser preciso
  desligar o Secure Boot só para o teste. Assinatura entra na v0.2.
- Grade com faixas de teste geradas, sem músicas da rádio.
- Sem Tailscale/Funnel, Jukebox Pix e Musinho nesta versão.
- SSH ligado com senha de protótipo, só para teste em rede local/VM.
EOF

# ---------------------------------------------------------------- arte
log "5/7 Arte, faixas de teste e configuração final do sistema"
python3 - "$R/usr/share/backgrounds/tatuape-radio-os.png" <<'PYEOF'
import sys
from PIL import Image, ImageDraw, ImageFont
W, H = 1920, 1080
img = Image.new("RGB", (W, H), (16, 16, 20))
d = ImageDraw.Draw(img, "RGBA")
for y in range(H):
    t = y / H
    d.line([(0, y), (W, y)], fill=(int(16 + 26*t), int(16 + 8*t), int(20 + 10*t)))
cx, cy = 1420, 430
for r, a in [(430, 28), (340, 42), (255, 60), (175, 85)]:
    d.ellipse([cx-r, cy-r, cx+r, cy+r], outline=(255, 122, 26, a), width=10)
d.ellipse([cx-52, cy-52, cx+52, cy+52], fill=(255, 122, 26, 255))
d.ellipse([cx-20, cy-20, cx+20, cy+20], fill=(16, 16, 20, 255))
bold = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
reg = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
d.text((120, 330), "TATUAPÉ", font=ImageFont.truetype(bold, 118), fill=(245, 245, 245))
d.text((120, 455), "RADIO OS", font=ImageFont.truetype(bold, 118), fill=(255, 122, 26))
d.text((126, 610), "Linux de transmissão · Rádio Tatuapé FM",
       font=ImageFont.truetype(reg, 40), fill=(200, 200, 205))
d.text((126, 670), "protótipo 0.1 — live de teste, sem instalar",
       font=ImageFont.truetype(reg, 34), fill=(150, 150, 158))
img.save(sys.argv[1])
PYEOF

# faixas de teste geradas (sem música de terceiros na ISO)
gen_track() {
  out="$1"; title="$2"; f1="$3"; f2="$4"; f3="$5"
  chroot "$R" ffmpeg -v error -y \
    -f lavfi -i "sine=frequency=$f1:duration=45" \
    -f lavfi -i "sine=frequency=$f2:duration=45" \
    -f lavfi -i "sine=frequency=$f3:duration=45" \
    -filter_complex "[0][1][2]amix=inputs=3:normalize=0,volume=0.16,tremolo=f=0.25:d=0.45,lowpass=f=2400,afade=t=in:st=0:d=2,afade=t=out:st=42:d=3[a]" \
    -map "[a]" -ar 44100 -ac 2 -codec:a libmp3lame -b:a 128k \
    -metadata title="$title" -metadata artist="Rádio Tatuapé FM (protótipo)" \
    -metadata album="Tatuapé Radio OS 0.1 — grade de teste" "$out"
}
gen_track /srv/radio/grade/01-teste-transmissao.mp3 "Teste de transmissão 01" 220 261.63 329.63
gen_track /srv/radio/grade/02-teste-transmissao.mp3 "Teste de transmissão 02" 174.61 220 261.63
gen_track /srv/radio/grade/03-teste-transmissao.mp3 "Teste de transmissão 03" 196 246.94 293.66
cp "$R/srv/radio/grade/01-teste-transmissao.mp3" "$R/srv/radio/emergencia.mp3"

# usuário, idioma, serviços
chroot "$R" /bin/bash -euo pipefail <<'EOF'
locale-gen pt_BR.UTF-8 en_US.UTF-8 >/dev/null
update-locale LANG=pt_BR.UTF-8
id radio >/dev/null 2>&1 || useradd -d /home/radio -s /bin/bash -c "Estúdio Rádio Tatuapé FM" radio
for g in sudo audio video plugdev netdev bluetooth cdrom dip; do
  getent group "$g" >/dev/null && usermod -aG "$g" radio || true
done
echo 'radio:tatuape' | chpasswd
passwd -l root >/dev/null
chown -R radio:radio /home/radio
chown -R radio:audio /srv/radio /opt/tatuape-radio
chmod 750 /srv/radio /srv/radio/grade /srv/radio/vinhetas
systemctl set-default graphical.target >/dev/null
systemctl enable NetworkManager lightdm ssh nftables \
  tatuape-primeiro-boot tatuape-icecast tatuape-liquidsoap \
  tatuape-painel tatuape-watchdog.timer >/dev/null 2>&1
systemctl disable icecast2.service liquidsoap.service >/dev/null 2>&1 || true
liquidsoap --check /opt/tatuape-radio/radio.liq
# cache do Liquidsoap pré-gerado: boot live não recompila a stdlib toda vez
{ echo 'settings.init.allow_root := true'; cat /opt/tatuape-radio/radio.liq; } > /tmp/radio-cache.liq
HOME=/root liquidsoap --cache-only /tmp/radio-cache.liq >/dev/null 2>&1 || true
if [ -d /root/.cache/liquidsoap ]; then
  mkdir -p /home/radio/.cache
  cp -a /root/.cache/liquidsoap /home/radio/.cache/
  chown -R radio:radio /home/radio/.cache
fi
rm -f /tmp/radio-cache.liq
# Mixxx sem diálogo de primeira vez: banco criado e biblioteca apontando
# para a grade e para ~/Musicas
HOME=/home/radio LANG=pt_BR.UTF-8 QT_QPA_PLATFORM=offscreen \
  timeout 20 mixxx >/dev/null 2>&1 || true
python3 - <<'PYEOF'
import sqlite3
p = "/home/radio/.mixxx/mixxxdb.sqlite"
c = sqlite3.connect(p)
c.executemany("INSERT OR IGNORE INTO directories(directory) VALUES (?)",
              [("/srv/radio/grade",), ("/home/radio/Musicas",)])
c.commit(); c.close()
PYEOF
rm -f /home/radio/.mixxx/mixxx.log
# menu sempre visível e sem pergunta de primeira vez
cat > /home/radio/.mixxx/mixxx.cfg <<'CFGEOF'
[Config]
hide_menubar 0
show_menubar_hint 0
CFGEOF
chown -R radio:radio /home/radio/.mixxx
update-initramfs -u -k all >/dev/null
EOF

# limpeza para imagem live (sem chaves clonadas, sem logs, sem cache)
rm -f "$R/usr/sbin/policy-rc.d" "$R/etc/ssh/ssh_host_"*_key \
      "$R/etc/ssh/ssh_host_"*_key.pub "$R/root/.bash_history"
printf '' > "$R/etc/machine-id"
rm -f "$R/var/lib/dbus/machine-id"
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$R/etc/resolv.conf"
find "$R/var/log" -type f -exec truncate -s 0 {} + 2>/dev/null || true
rm -rf "$R/tmp/"* "$R/var/tmp/"* "$R/root/.cache" "$R/home/radio/.cache"
chroot "$R" dpkg-query -W -f='${Package}\t${Version}\n' > "$WORK/pacotes.txt" || true
du -sh "$R" || true
cleanup_mounts
trap - EXIT

# ---------------------------------------------------------------- ISO
log "6/7 SquashFS + bootloader (BIOS e UEFI)"
rm -rf "$ISO_STAGE"
mkdir -p "$ISO_STAGE/live" "$ISO_STAGE/boot/grub" "$ISO_STAGE/tatuape"
KERNEL="$(ls "$R"/boot/vmlinuz-* | sort -V | tail -1)"
INITRD="$(ls "$R"/boot/initrd.img-* | sort -V | tail -1)"
log "kernel: $KERNEL"
cp "$KERNEL" "$ISO_STAGE/live/vmlinuz"
cp "$INITRD" "$ISO_STAGE/live/initrd.img"
cp "$R/usr/share/backgrounds/tatuape-radio-os.png" "$ISO_STAGE/boot/grub/background.png"
cp "$R/usr/share/doc/tatuape-radio-os/LEIA-ME.txt" "$ISO_STAGE/tatuape/LEIA-ME.txt"
cp "$WORK/pacotes.txt" "$ISO_STAGE/tatuape/pacotes.txt"
rm -rf "$R/dev/"* "$R/proc/"* "$R/sys/"* "$R/run/"* "$R/tmp/"* 2>/dev/null || true
cat > "$WORK/pseudo-dev.txt" <<'PSEUDO'
/dev/console c 600 0 0 5 1
/dev/null c 666 0 0 1 3
/dev/zero c 666 0 0 1 5
/dev/full c 666 0 0 1 7
/dev/random c 666 0 0 1 8
/dev/urandom c 666 0 0 1 9
/dev/tty c 666 0 0 5 0
/dev/ptmx c 666 0 0 5 2
/dev/pts d 755 0 0
/dev/shm d 1777 0 0
PSEUDO
mksquashfs "$R" "$ISO_STAGE/live/filesystem.squashfs" \
  -comp zstd -Xcompression-level 12 -b 1M -processors 2 -no-progress \
  -pf "$WORK/pseudo-dev.txt" \
  -e 'proc/*' 'sys/*' 'run/*' 'tmp/*' 'var/cache/apt/archives/*.deb'

cat > "$ISO_STAGE/boot/grub/grub.cfg" <<EOF
set default=0
set timeout=5
insmod part_gpt
insmod part_msdos
insmod iso9660
insmod png
insmod gfxterm
if loadfont unicode; then
  set gfxmode=auto
  terminal_output gfxterm
  background_image /boot/grub/background.png
fi
set menu_color_normal=white/black
set menu_color_highlight=black/light-red

menuentry "Tatuapé Radio OS $VERSION — Estúdio (Mixxx + streaming)" {
  linux /live/vmlinuz boot=live username=radio hostname=tatuape-radio locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo console=tty0 console=ttyS0,115200 loglevel=3 systemd.show_status=auto
  initrd /live/initrd.img
}
menuentry "Tatuapé Radio OS $VERSION — Servidor (sem tela, só streaming)" {
  linux /live/vmlinuz boot=live username=radio hostname=tatuape-radio locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo console=tty0 console=ttyS0,115200 loglevel=3 systemd.show_status=auto systemd.unit=multi-user.target
  initrd /live/initrd.img
}
menuentry "Tatuapé Radio OS $VERSION — Recuperação" {
  linux /live/vmlinuz boot=live username=radio hostname=tatuape-radio console=tty0 console=ttyS0,115200 systemd.unit=rescue.target
  initrd /live/initrd.img
}
EOF

log "7/7 Gerando ISO híbrida"
rm -f "$ISO_OUT"
grub-mkrescue -o "$ISO_OUT" "$ISO_STAGE" -- -volid TATUAPE_RADIO_OS
cp "$R/usr/share/doc/tatuape-radio-os/LEIA-ME.txt" "$OUT_DIR/LEIA-ME-Tatuape-Radio-OS-$VERSION.txt"
(cd "$OUT_DIR" && sha256sum "$ISO_NAME" > "$ISO_NAME.sha256")
ls -lh "$ISO_OUT"
cat "$OUT_DIR/$ISO_NAME.sha256"
file "$ISO_OUT" || true
log "ISO pronta: $ISO_OUT"
