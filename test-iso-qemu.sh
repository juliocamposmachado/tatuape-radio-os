#!/usr/bin/env bash
# Teste isolado da ISO em QEMU: boot, painel, stream com bytes reais e screenshot.
set -uo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ISO="${TATUAPE_ISO:-$PROJECT_DIR/dist/Tatuape-Radio-OS-0.1-prototipo-amd64.iso}"
WORK="${TATUAPE_QEMU_WORK:-$PROJECT_DIR/build/v0.1/qemu-test}"
mkdir -p "$WORK"
SERIAL="$WORK/serial.log"
SHOT_PPM="$WORK/tela.ppm"
SHOT_PNG="${TATUAPE_SCREENSHOT:-$PROJECT_DIR/dist/Tatuape-Radio-OS-0.1-teste-qemu.png}"
MON="/tmp/tatuape-qemu-monitor.sock"
rm -f "$SERIAL" "$SHOT_PPM" "$MON"

if ! command -v qemu-system-x86_64 >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y -qq --no-install-recommends qemu-system-x86 >/dev/null
fi

echo "QEMU: ligando VM isolada (1280 MB RAM, rede só com portas de teste)"
qemu-system-x86_64 \
  -m 1280 -smp 2 \
  -cdrom "$ISO" -boot d \
  -display none -serial "file:$SERIAL" \
  -monitor "unix:$MON,server,nowait" \
  -netdev user,id=net0,hostfwd=tcp:127.0.0.1:18000-:8000,hostfwd=tcp:127.0.0.1:18080-:8080,hostfwd=tcp:127.0.0.1:12222-:22 \
  -device e1000,netdev=net0 \
  -audiodev none,id=aud0 -device intel-hda -device hda-output,audiodev=aud0 \
  -no-reboot >"$WORK/qemu.log" 2>&1 &
QPID=$!
cleanup() { kill "$QPID" 2>/dev/null || true; wait "$QPID" 2>/dev/null || true; }
trap cleanup EXIT

ok_panel=0; ok_stream=0; ok_marker=0
for i in $(seq 1 90); do
  sleep 5
  if [ "$ok_panel" = 0 ] && curl -fsS --max-time 10 http://127.0.0.1:18080/api/status > "$WORK/painel.json" 2>/dev/null; then
    ok_panel=1; echo "[$((i*5))s] painel respondeu"; cat "$WORK/painel.json"; echo
  fi
  if [ "$ok_stream" = 0 ]; then
    bytes=$(curl -s --max-time 15 -o "$WORK/stream-trecho.mp3" -w '%{size_download}' \
      http://127.0.0.1:18000/tatuape.mp3 2>/dev/null || echo 0)
    if [ "${bytes:-0}" -gt 16384 ]; then
      ok_stream=1; echo "[$((i*5))s] stream com som real: $bytes bytes baixados"
    fi
  fi
  grep -q "TATUAPE-RADIO-OS-PRONTO" "$SERIAL" 2>/dev/null && ok_marker=1
  echo "[$((i*5))s] painel=$ok_panel stream=$ok_stream marcador_boot=$ok_marker"
  [ "$ok_panel" = 1 ] && [ "$ok_stream" = 1 ] && break
  kill -0 "$QPID" 2>/dev/null || { echo "QEMU saiu antes da hora"; break; }
done

# espera o desktop/Mixxx assentar e fotografa a tela da VM
# (QEMU emulado é lento; em hardware real o Mixxx abre em segundos)
sleep 240
python3 - "$MON" "$SHOT_PPM" <<'PYEOF' || true
import socket, sys, time
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(sys.argv[1]); time.sleep(0.5)
s.sendall(f"screendump {sys.argv[2]}\n".encode()); time.sleep(2)
s.close()
PYEOF
if [ -f "$SHOT_PPM" ]; then
  python3 - "$SHOT_PPM" "$SHOT_PNG" <<'PYEOF' || true
import sys
from PIL import Image
Image.open(sys.argv[1]).save(sys.argv[2])
print("screenshot:", sys.argv[2])
PYEOF
fi
grep -q "TATUAPE-RADIO-OS-PRONTO" "$SERIAL" 2>/dev/null && ok_marker=1
echo "RESULTADO painel=$ok_panel stream=$ok_stream marcador_boot=$ok_marker"
echo "--- últimas linhas do serial ---"
tail -30 "$SERIAL" 2>/dev/null || true
[ "$ok_panel" = 1 ] && [ "$ok_stream" = 1 ]
