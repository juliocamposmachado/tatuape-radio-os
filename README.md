# Tatuapé Radio OS

Linux próprio de transmissão da **Rádio Tatuapé FM** (Like Look Solutions),
especializado em streaming de rádio.

> **Estado: protótipo 0.1 de teste.** ISO live amd64 baseada em Debian 13
> mínimo. Não é um Linux do zero e ainda não é um sistema de produção:
> não tem instalador em disco nem persistência.

Autor do projeto: **Julio Cesar Campos Machado** (@JulioCamposMachado),
CEO da Rádio Tatuapé FM e fundador da Like Look Solutions.

## A ideia

Uma máquina de rádio que liga e já transmite, com o Mixxx visível na tela
para o operador acompanhar a grade, e uma reserva automática para nunca
haver silêncio:

- **Mixxx visível** abre sozinho no desktop, com a biblioteca apontando
  para a grade e a saída de som configurada para a primeira placa real.
- **Liquidsoap é o mestre do ar**: sem Mixxx, toca a grade embaralhada;
  quando o Mixxx conecta ao vivo (harbor), ele assume; ao desconectar,
  a grade volta sozinha. Último fallback: faixa de emergência.
- **Icecast** serve o stream principal em MP3 128 kbps / 44,1 kHz
  (`/tatuape.mp3`, alias `/estudio.mp3`).
- **Painel de estado** somente leitura na porta 8080: serviços, mounts,
  ouvintes, título no ar, bitrate, memória, disco e arquivos da grade.
- **Watchdog** prova som real (bytes do stream), não só "serviço ativo",
  com carência de inicialização para não reiniciar o Liquidsoap no meio
  da subida em máquina lenta.
- Desktop leve (Openbox), pt-BR, teclado ABNT2, fuso America/Sao_Paulo,
  firewall nftables e logs com teto de tamanho.

## Modos de boot

1. **Estúdio** — desktop + Mixxx + streaming.
2. **Servidor** — sem tela, só streaming (`multi-user.target`).
3. **Recuperação** — alvo de resgate do systemd (`rescue.target`).

## Testar a ISO (sem instalar)

A ISO 0.1 tem 992 MB e **não fica neste repositório** (limite de arquivo
do GitHub); o checksum dela está em [`docs/ISO-0.1.sha256`](docs/ISO-0.1.sha256).
Ela é live: roda de VM ou pendrive e não apaga nada do disco.

- VM: amd64, 2 CPUs, pelo menos 2 GB de RAM, placa de som ativada.
- Pendrive: grave com balenaEtcher ou Rufus em modo DD.
- Login automático: usuário `radio`, senha de protótipo `tatuape`.
- Stream: `http://127.0.0.1:8000/tatuape.mp3`
- Painel: `http://127.0.0.1:8080/`

### Mixxx ao vivo

Preferências → Live Broadcasting → Icecast 2:

| Campo | Valor |
|---|---|
| Host | `127.0.0.1` |
| Porta | `8001` |
| Mount | `/mixxx` |
| Login | `source` |
| Senha | `tatuape-live` (protótipo) |

## Construir a ISO

Requer máquina Debian/Ubuntu amd64 e root (debootstrap, chroot, mounts):

```bash
sudo ./build-iso.sh
```

Saída padrão em `dist/`; área de build em `build/`. Caminhos podem ser
sobrescritos com `TATUAPE_BUILD_DIR` e `TATUAPE_OUT_DIR`.

Teste isolado em QEMU (boot, painel, stream com bytes reais, screenshot):

```bash
./test-iso-qemu.sh
```

## Prova da 0.1

Teste final em QEMU isolado (emulação, sem KVM), registrado em
[`docs/PROVA-0.1.md`](docs/PROVA-0.1.md): boot completo, painel
respondendo, stream com 3.164.000 bytes reais baixados e Mixxx aberto
em português, sem diálogos de primeira vez, com as 3 faixas de teste
na biblioteca.

## Limites honestos da 0.1

- Sem instalador em disco e sem persistência (sessão na memória).
- Boot UEFI sem Secure Boot assinado: em máquina real pode ser preciso
  desligar o Secure Boot só para o teste.
- Grade com faixas de teste geradas, sem músicas da rádio.
- Sem Tailscale/Funnel, Jukebox Pix e Musinho nesta versão.
- **Senhas de protótipo** (`tatuape`, `tatuape-live`, `tatuape-source`,
  `tatuape-admin`): trocar todas antes de qualquer uso real. SSH ligado
  só para teste em rede local/VM.
- Ainda não provado em hardware real nem com a biblioteca verdadeira.

## Rumo da v0.2

Instalador com persistência, senhas trocadas no primeiro boot, grade e
vinhetas reais, Tailscale/Funnel, Jukebox, Musinho e assinatura Secure
Boot — nessa ordem de risco, um passo provado por vez.
