# Prova do protótipo 0.1 — 29/12/2026

Ambiente: QEMU isolado em emulação (sem KVM), 1280 MB de RAM, 2 vCPUs,
placa de som HDA emulada e rede só com portas de teste encaminhadas.
Nenhuma máquina de produção foi tocada.

## ISO testada

- `Tatuape-Radio-OS-0.1-prototipo-amd64.iso` — 992 MB, híbrida BIOS+UEFI
- SHA-256: `003968acfbc36e126160700c805718b8d19528359635794ab514e04a7ffdcceb`

## Resultado do teste final (modo Estúdio)

- Marcador de boot `TATUAPE-RADIO-OS-PRONTO` no console: **sim**
- Painel `http://127.0.0.1:8080/api/status` respondendo: **sim**
- Stream `/tatuape.mp3` com som real: **3.164.000 bytes baixados**
- Screenshot: Mixxx aberto em português, menu visível, sem diálogos de
  biblioteca/áudio/menu, biblioteca com as 3 faixas de teste
- Serviços sem unidades falhadas no modo Servidor: Icecast, Liquidsoap,
  painel, NetworkManager e nftables ativos

## O que a prova não cobre

- Hardware real (placa de som, Wi-Fi, UEFI com Secure Boot ligado)
- Biblioteca verdadeira da rádio e grade longa
- Mixxx transmitindo ao vivo pelo harbor em sessão longa
- Queda e volta automática em máquina real
- Audiência: ISO própria não resolve audiência nem queda de rede
