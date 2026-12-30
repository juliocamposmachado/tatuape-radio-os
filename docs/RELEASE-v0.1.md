Primeiro protótipo do **Tatuapé Radio OS**, Linux próprio de transmissão
da **Rádio Tatuapé FM** (Like Look Solutions), de
**Julio Cesar Campos Machado** (@JulioCamposMachado).

ISO live amd64 baseada em Debian 13 mínimo: liga em VM ou pendrive, abre
o Mixxx visível, transmite com o Liquidsoap como mestre (grade de
reserva, nunca silêncio), Icecast em 128 kbps e painel de estado na
porta 8080.

## Arquivos

- `Tatuape-Radio-OS-0.1-prototipo-amd64.iso` — a ISO live (não instala
  nada em disco).
- `Tatuape-Radio-OS-0.1-prototipo-amd64.iso.sha256` — checksum para
  conferir o download: `sha256sum -c Tatuape-Radio-OS-0.1-prototipo-amd64.iso.sha256`
- `LEIA-ME-Tatuape-Radio-OS-0.1.txt` — uso rápido e senhas de protótipo.
- `Tatuape-Radio-OS-0.1-teste-qemu.png` — tela da prova em QEMU.

Esta ISO foi construída pelo GitHub Actions a partir do código deste
repositório e passou no teste isolado em QEMU (boot completo, painel
respondendo e stream com bytes reais) antes da publicação.

## Atenção — protótipo de teste

- Sem instalador em disco e sem persistência; a sessão roda na memória.
- **Senhas de protótipo** (`radio`/`tatuape`, `tatuape-live`,
  `tatuape-source`, `tatuape-admin`): trocar todas antes de qualquer
  uso real. SSH ligado só para teste em rede local/VM.
- Boot UEFI sem Secure Boot assinado; em máquina real pode ser preciso
  desligar o Secure Boot só para testar.
- Grade com faixas de teste geradas, sem músicas da rádio.
- Ainda não provado em hardware real nem com a biblioteca verdadeira.
