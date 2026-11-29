# ncscripts - NCommerce 2.0 (branch v2)

Objetivo: instaladores e atualizacoes que aguentam interrupcao (janela fechada,
PC desligado, queda de rede): idempotentes, retomaveis, com trava, log e
veredito, sem deixar a loja pior que antes (baixa e confere tudo antes de
trocar; volta ao estado anterior quando a troca falha).

Nada aqui foi publicado: o GitHub `master` (de onde as lojas puxam scripts) nao
mudou. Nomes de arquivos, servicos, tarefas e a conversa com o mestre sao os
mesmos de antes.

## Como testar

    tests/run.sh             Linux: instalador, update.sh, lib e guarda (container sem rede)
    tests/run.sh volta       so um grupo (lib, codigo, interromper, nativo, atualizar, volta, guard...)
    tests/run-windows.sh     Windows: PSScriptAnalyzer (sintaxe/comandos do PowerShell 5.1,
                             so ASCII) + Pester no PowerShell 7 do Linux, com docker/curl de mentira
    tests/run-windows.sh update

A primeira execucao do run-windows.sh precisa de internet (monta a imagem com
Pester e PSScriptAnalyzer). Os testes nunca usam o Docker de verdade da maquina
(o docker dentro do container e o de mentira de tests/fake/bin).

Ultima rodada (2026-11-20, noite): Linux 259 conferencias + guarda 29, 0 erradas;
Windows: analise 11 arquivos 0 problemas, Pester 77 testes, 0 falhas.

## Feito

Linux
- Instalador interrompivel e retomavel (trava flock, estado em
  ~/.ncommerce-docker/instalacao.estado, log em ~/ncommerce-logs, veredito final,
  atalho de retomada no login).
- update.sh so troca depois de baixar tudo; copia do banco quando a versao muda
  migrations; volta para a anterior se nao liga; Ctrl+C e queda tratados.
- update-host.sh: pacote inteiro conferido (bash -n, sh -n, compose config) antes de trocar.
- guard.sh: religa container parado, termina troca interrompida, recarrega a si mesmo.
- Volta ao estado anterior no instalador (nova nesta rodada): numa loja que ja
  funcionava, o instalador guarda compose, .env e imagens em uso em
  /opt/ncommerce/control/antes-da-instalacao. Se a execucao falhar e a API nao
  responder, volta tudo, religa e diz o resultado. Download cortado no
  --reinstalar devolve a etiqueta latest. Versao nova que muda o banco no
  --reinstalar guarda copia antes. Atualizacao morta no download (update.state
  "pull") e desfeita pelo instalador. Copia com mais de 2 dias e descartada; o
  update.sh apaga a copia quando atualiza.
- Bug corrigido: a primeira atualizacao de uma loja (sem nenhum
  atualizacao-*.log) parava em silencio no `ls | tail` com pipefail.

Windows
- instalador-lib.ps1: log, trava (Mutex Global\NCommerceInstalador, o Windows
  solta se o processo morrer), estado em C:\ProgramData\NCommerce\instalacao.estado,
  escrita atomica, .env UTF-8 sem BOM, download que continua, conferencia do zip
  de backup (ZipCrypto) e ajudantes de docker/compose/dump/update.state.
- instalador_windows.ps1 (trabalho do agente anterior, validado e commitado):
  10 etapas retomaveis, tarefa "NCommerce Instalador Retomar" no logon, aviso por
  WhatsApp depois do reinicio, modo reparo sem codigo. Nesta rodada: volta ao
  estado anterior igual ao Linux, compose conferido (docker compose config)
  antes de entrar no lugar, copia do banco no -Reinstalar, atualizacao
  interrompida desfeita antes do compose up, instalador-lib.ps1 copiado para C:\NCommerce.
- ncommerce-update.ps1 (novo): porta do update.sh (trava, log em
  C:\NCommerce\logs\atualizacao-*.log, scripts novos primeiro e segue com o
  atualizador novo, download inteiro antes de trocar com NCOMMERCE_TAG=latest so
  no processo, copia do banco, volta para a anterior se nao liga, espera o
  veredito da guarda, control\update.state no formato do Linux).
  -Recuperar: chamado no logon pelo ncommerce-docker-startup.bat; desfaz
  download pela metade (etiqueta latest), conserta .env vazio e tag keep- que sumiu.
- ncommerce-docker-update.bat: chama o ncommerce-update.ps1; sem ele, o jeito antigo.
- ncommerce-docker-startup.bat: -Recuperar antes do compose up; com "pull"
  (atalho antigo) busca o ncommerce-update.ps1 e passa a atualizacao para ele.
- update-host.ps1: zip inteiro, cada .ps1 pelo parser e o compose pelo
  `docker compose config` antes de trocar qualquer arquivo; troca atomica; nao
  depende da lib (loja antiga ainda nao tem).
- rollback.bat: instrucoes de troca manual quando a guarda esta parada.

Passagem das lojas antigas (Windows): o update.bat antigo roda o update-host.ps1
antigo (copia o update-host.ps1 novo, o startup.bat novo e o update.bat.new),
depois chama o startup.bat NOVO com "pull", que roda o update-host.ps1 novo
(traz ncommerce-update.ps1 e instalador-lib.ps1) e entrega a atualizacao ao
ncommerce-update.ps1 -SemScripts. O bloco do "pull" e um bloco so do cmd, para o
arquivo poder ser trocado enquanto roda. Isso NAO foi rodado num Windows.

## Nao verificado (precisa de maquina de teste)

- Nada do Windows rodou num Windows: os .bat nao foram executados; WSL, Docker
  Desktop, tarefas agendadas, firewall, SSH, AnyDesk, assinatura Authenticode,
  QuickEdit/botao X, Ctrl+C real no console, Mutex Global entre sessoes.
  O que foi testado roda no PowerShell 7 do Linux; o alvo e o 5.1 (so a analise
  estatica cobre a compatibilidade).
- Ctrl+C no meio do ncommerce-update.ps1 (o finally) so foi lido, nao testado;
  o processo morto (janela fechada) foi testado.
- A volta ao estado anterior nao desfaz o banco: uma versao nova que ja migrou
  o banco e voltou fica com o banco migrado (a copia antes-de-atualizar fica em
  backups/ para o suporte).
- Linux: so no container com docker/sudo/apt de mentira.

## Roteiro de teste manual (maquina de teste, nunca uma loja)

Preparar o pacote do v2 (no PC de desenvolvimento):

    git -C ncscripts archive --format=zip --prefix=ncscripts-master/ -o ncscripts-v2.zip v2
    git -C ncscripts archive --format=tar.gz --prefix=ncscripts-master/ -o ncscripts-v2.tar.gz v2

Para forcar um download grande sem publicar versao nova, tire so a etiqueta da
imagem em uso (o container continua rodando): `docker image rm
registry.ncommerce.app:5050/ncommerce/api:latest`. O proximo pull baixa ~1 GB.

Linux (Ubuntu 22.04/24.04, codigo de instalacao de uma empresa de teste)
1. Extrair o zip, `./instalador_linux.sh`. Na etapa 7 (download) fechar o
   terminal. Rodar de novo: continua; `~/.ncommerce-docker/instalacao.estado`
   tem as etapas; `~/ncommerce-logs/instalacao-*.log` tem as duas execucoes.
2. Abrir duas vezes ao mesmo tempo: a segunda diz que ja esta aberto.
3. Desligar a maquina (botao) na etapa 9 (restauracao). Ligar e entrar: o
   atalho de retomada abre o instalador e termina; o banco e restaurado uma vez.
4. Atualizar com o v2: servir o tar.gz (`python3 -m http.server` na pasta) e
   rodar `NCOMMERCE_SCRIPTS_URL=http://IP:8000/ncscripts-v2.tar.gz /opt/ncommerce/update.sh`.
   Com a etiqueta api:latest tirada, puxar o cabo de rede no meio do download:
   veredito "A LOJA CONTINUA NA VERSAO EM QUE ESTAVA"; `docker image inspect -f
   {{.Id}} .../api:latest` igual ao `docker inspect -f {{.Image}}` do container
   da api; sem /opt/ncommerce/control/update.state. Religar a rede e atualizar de
   novo: "ATUALIZACAO CONCLUIDA".
5. Mesma coisa com Ctrl+C no download, e com kill -9 no meio do "Trocando para
   a versao nova" (a guarda religa em ate ~1 min; atualizar de novo termina).
6. Volta do instalador: na pasta extraida, trocar em docker/docker-compose.yml
   `"3000:3000"` por `"22:3000"` (a 22 e do SSH) e rodar o instalador na loja
   instalada: deve aparecer "A LOJA VOLTOU PARA COMO ESTAVA ANTES DESTA
   INSTALACAO" e o sistema abrir. Desfazer a troca e rodar de novo: termina ok e
   some /opt/ncommerce/control/antes-da-instalacao.
7. Loja com os scripts antigos (instalada pelo master): trocar a linha URL= do
   /opt/ncommerce/update-host.sh pelo endereco do tar.gz do v2 e usar o atalho
   Atualizar: os scripts novos entram e a atualizacao termina.
8. `./rollback.sh lista` e `./rollback.sh` (volta para a anterior boa).

Windows (10 22H2 ou 11; VM serve se tiver virtualizacao aninhada)
1. Extrair o zip do v2 (com codigo-instalacao.txt) e abrir InstaladorWindows.bat.
   No Windows recem-formatado ele pede reinicio para o WSL2: depois de entrar,
   a tarefa "NCommerce Instalador Retomar" abre o instalador sozinha.
2. Na etapa 7, encerrar o powershell.exe pelo Gerenciador de Tarefas (equivale
   ao X). Abrir de novo: continua. Conferir C:\ProgramData\NCommerce\instalacao.estado
   e C:\NCommerce\logs\instalacao-*.log.
3. Clicar dentro da janela durante o download: nao pode congelar (QuickEdit
   desligado). O X da janela some no console classico (no Windows Terminal nao).
4. Reset da VM na etapa 9: ao entrar, retoma e termina; restaura uma vez.
5. Duas janelas do instalador: a segunda espera ~30 s e diz que ja esta aberto.
6. Atualizar com o v2: num cmd, `set NCOMMERCE_SCRIPTS_ZIP_URL=file:///C:/teste/ncscripts-v2.zip`
   e `C:\NCommerce\ncommerce-docker-update.bat`. Com a etiqueta api:latest tirada,
   encerrar o powershell no meio do download. Sair e entrar no Windows (a tarefa
   de logon roda o -Recuperar): a loja sobe na versao de antes, a etiqueta
   api:latest volta para a imagem do container e some C:\NCommerce\control\update.state.
   Atualizar de novo: "ATUALIZACAO CONCLUIDA", log em C:\NCommerce\logs\atualizacao-*.log.
7. Passagem de loja antiga: numa loja instalada pelo master, trocar o $ZipUrl do
   C:\NCommerce\update-host.ps1 pelo file:///C:/teste/ncscripts-v2.zip e usar o
   atalho Atualizar NCommerce (o .bat antigo). Esperado: scripts novos copiados,
   C:\NCommerce\ncommerce-update.ps1 e instalador-lib.ps1 presentes, a atualizacao
   termina com veredito, e na proxima vez o ncommerce-docker-update.bat ja e o novo.
8. Volta do instalador: trocar `"3000:3000"` por `"22:3000"` no
   docker\docker-compose.yml da pasta extraida e rodar o instalador na loja
   instalada: "A LOJA VOLTOU PARA COMO ESTAVA". Desfazer e rodar de novo: ok.
9. rollback.bat lista / rollback.bat; parar o guard (`docker compose stop guard`)
   e rodar de novo: mostra a troca manual.

## Falta / ideias

- Rodar o roteiro acima numa maquina de teste antes de publicar no master.
- Publicar = merge no master do GitHub (decisao do Ariel).

## Ajustes (branch `v2-ajustes`, 2026-11-21)

- Endereco do mestre: os instaladores, o compose e o `update.sh`/`migrate-endpoints.ps1` ja usavam
  `https://api.ncommerce.app` (o update troca a linha `NCOMMERCE_SERVER_URL` do `.env.production` do volume). A guarda
  (`docker/guard.sh`) agora tambem le o endereco antigo `https://ncommerce.app:3001` como o novo ao mandar o alerta de
  volta de versao, para o caso de o `.env` ainda nao ter sido trocado. A API da loja faz o mesmo sozinha
  (`NcommerceServer.master_url`), entao a troca nao depende mais de reescrever o `.env`.
- `advanced/setup4.sh.old` ainda cita o endereco antigo: arquivo morto, nao mexido.

## Desinstaladores (branch `v2-tipo-fixo`, 23/11)

Um por sistema que os instaladores suportam. Todos: mostram o que vao fazer, pedem para digitar DESINSTALAR, fazem
por padrao uma COPIA fora da instalacao antes de remover (se a copia falhar, nada e removido), removem so o que o
instalador cria e listam o resto no fim ("remova a mao se quiser"), aguentam interrupcao (estado de etapas, a copia
nao e refeita) e tem modo simular. Nada foi rodado de verdade: so nos containers de teste com os fakes.

- Linux Docker: `desinstalador_linux.sh` [--simular] [--sem-backup] [--backup-em PASTA]. Funcoes comuns em
  `lib/desinstalador.sh`. Copia em `~/ncommerce-backup-desinstalacao-<data>` (700): dump do `ncommerce_api_production`
  (conferido: gzip inteiro + "Dump completed"), `/opt/ncommerce` inteiro, plugins e os volumes (menos mysql_data,
  api_log, api_print) em .tar.gz via `docker run` com uma imagem ja presente. Remove: unidades `ncommerce-*`
  (anydesk-id, net-check, tunnel-route), retomada do instalador, `compose down --volumes` (+ sobras por rotulo do
  projeto), imagens `*/ncommerce/api|web` de qualquer etiqueta, `docker logout` dos registries com login do root,
  rota /32 do tunel (ip route e NetworkManager), regra udev 70-printers -> /dev/null, keepalive do SSH, ufw 3000/4200,
  `/opt/ncommerce`, atalho Atualizar NCommerce, `~/.ncommerce-docker`. Fica (lista): Docker, grupo docker, imagens
  genericas mysql/redis/docker-cli, AnyDesk, openssh-server, ufw 22, arp-scan, `Documentos/ncommerce` (plugins, ja na
  copia), `~/ncommerce-logs`. Estado em `~/.ncommerce-desinstalacao` (apagado no fim). Recusa rodar com o instalador ou
  o update.sh abertos (trava `~/.ncommerce-docker/instalador.lock`).
- Nativo (Ubuntu e WSL): `advanced/desinstalador_nativo.sh`, mesmas opcoes. Copia: dump, `~/NCommerce` sem
  node_modules/.git/log/tmp/dist/vendor/bundle, `.env.production`, `/etc/environment`, sites do nginx, linhas do cron.
  Remove: sites ncommerce/ncommerce-api do nginx, linhas do NCommerce no cron (usuario e root), Sidekiq e tunel nativos,
  sidekiq.service antigo, banco `ncommerce_api_production` e usuario `'ncommerce'@'localhost'`, as linhas do .env que o
  instalador pos no `/etc/environment` (guardadas antes em `~/.ncommerce-desinstalacao-nativo`, 600), `~/NCommerce`,
  atalho Restauracao, `~/.ncommerce-progress`, `/var/lib/ncommerce-nativo`, keepalive do SSH. Fica (lista): rbenv/Ruby,
  nginx/Passenger, MySQL, Redis compilado, Chrome, Java, Prince, phantomjs, drivers, AnyDesk/TeamViewer, Dropbox,
  bloco nlabs do ~/.ssh/config; no WSL, o lado Windows (tarefa "NCommerce WSL Startup", C:\NCommerce\wsl, firewall,
  portproxy, distro).
- Windows Docker: `DesinstaladorWindows.bat` -> `windows/desinstalador_windows.ps1` [-Simular] [-SemBackup]
  [-PastaBackup X] [-Confirmacao DESINSTALAR]. Copia em `C:\NCommerce-backup-desinstalacao-<data>` (nao em Documentos:
  costuma ir para o OneDrive e a copia tem token e senhas), montada em `.parcial` e renomeada quando completa; para
  guard/api/web antes do dump. Remove: projeto `ncommerce` (containers, rede, 10 volumes), imagens api/web, login do
  registry, tarefas "NCommerce Docker Startup/Instalador Retomar/Aviso Reinicio/Impressoras USB", regras de firewall
  "NCommerce TCP 3000/4200, LPD 515", atalhos, `C:\NCommerce` (menos `wsl`), `C:\ProgramData\NCommerce`, plugins.
  Fica (lista): Docker Desktop, WSL, imagens genericas, AnyDesk (trocar a senha do acesso nao supervisionado), OpenSSH,
  LPD, driver Bematech, rede Privada, grupo docker-users. Log e estado em `C:\ProgramData\NCommerce-desinstalacao`.
- Testes: `tests/run.sh desinstalar` (Linux Docker + nativo, fakes novos: crontab, volumes/down/image ls/logout/rm no
  docker, banco nativo no mysql) e `tests/windows/uninstaller.Tests.ps1` (fakes em `tests/windows/fake/`).
- Nao verificado: nada rodou num Windows nem num Linux de verdade (tarefas agendadas, firewall, docker cp do Docker
  Desktop, .bat/UAC; no Linux: systemd, nmcli, ufw, sshd reais).

## Trocar o tipo da loja (branch `v2-trocar-tipo`, 23/11)

Pedido do Ariel: script para trocar o tipo (restaurante / comercio em geral / industria), fora da raiz, um por sistema.
A troca APAGA o banco e recria a loja como instalacao nova do tipo novo; o trabalho no banco e das tarefas
`store:commerce_type:{check,prepare,reset,notify_master}` da API da loja (NOTAS-V2 do ncommerce_api); o mestre
registra o evento em `POST /companies/commerce_type_change` (NOTAS-V2 do ncommerce_server_api).

- Pasta `manutencao/`: `trocar_tipo_linux.sh` (Docker), `trocar_tipo_nativo.sh` (Ubuntu/WSL sem Docker),
  `TrocarTipoWindows.bat` -> `windows/trocar_tipo_windows.ps1`. Roteiro comum do Linux em `lib/trocar_tipo.sh`; as
  funcoes Docker do desinstalador (compose, wait_mysql, dump_to, archive_volume...) foram para `lib/loja_docker.sh` e
  servem aos dois.
- Fluxo: aviso (o que some, o que fica) -> tipo (menu 1/2/3 ou `--tipo`/`-Tipo`) -> `check` (recusa com caixa ou
  comanda aberta ou mesmo tipo; diz quais) -> mestre em dry run -> plano
  -> digitar APAGAR TUDO -> desliga a loja (Docker: `control/pausa` + `compose stop guard web api`; nativo: nginx e
  Sidekiq) -> copia em `~/ncommerce-backup-troca-tipo-<data>` / `C:\NCommerce-backup-troca-tipo-<data>`: dump
  conferido (gzip + "Dump completed") e RESTAURADO no banco temporario `ncommerce_troca_conferencia`, contagem de
  linhas de todas as tabelas igual nos dois (arquivos `conferencia-*.txt`), mais configuracao e volumes; qualquer falha
  para, religa a loja e nada e apagado -> `prepare` (manter.json + notas-fiscais.csv na copia, montada em /troca no
  `compose run` da API) -> `reset` -> `notify_master` (3 tentativas; se falhar, a troca vale e rodar de novo avisa) ->
  liga a loja -> mensagem final (copia, tipo novo, admins com a mesma senha, o que configurar de novo, sem usuarios
  de exemplo: so os admins e o usuario interno do iFood, decisao X1 de 23/11).
- Avisos com SEGUIR (decisao X2 do Ariel, 23/11): nota fiscal sem resposta da SEFAZ (`check`/`prepare` saem com 7) e
  mestre fora do ar no dry run (`notify_master` sai com 8: sem conexao, timeout ou 5xx) NAO impedem mais. O script
  mostra o aviso e pede para digitar SEGUIR (`-Seguir SEGUIR` no Windows, para o suporte por SSH); outra resposta
  cancela sem mudar nada. Com SEGUIR nas notas, o `prepare` recebe `PENDING_NOTES=SEGUIR`; se ele ainda sair com 7
  (continuando uma troca, ou nota nova depois da conferencia), o SEGUIR e pedido ali. Mestre que RECUSA (6: 4xx ou
  sem token) continua parando. Com o mestre fora do ar, a troca acontece so na loja: o `notify_master` do fim tenta 3
  vezes e, se falhar, o estado fica e rodar de novo avisa (o mestre e idempotente pelo `change_id`). Aviso automatico
  na proxima sincronizacao: nao feito (o banco da loja e novo e nao ha onde guardar a pendencia sem migration; a
  rerun ja cobre). `--simular`/`-Simular` mostra os avisos e diz que pediria SEGUIR. Nativo: os `notas_input/*.envio`
  (pasta do `NFCE_JAR` do .env.production ou /etc/environment) vao tambem em `nfce-sem-resposta/` na copia; no Docker
  a pasta inteira ja vai no volume `nfce_data`. Fake: `/fake/state/loja/notas`, knob `master_dry_down`.
- O rake roda num container de uma vez (`compose run --rm --no-deps -T --entrypoint bash api`), com o
  `/env/.env.production` carregado e `NFCE_DATA=/data/nfce` (os links de /opt/nfce so existem no entrypoint).
- Retomada (estado em `~/.ncommerce-troca-tipo` / `C:\ProgramData\NCommerce-troca-tipo`): copia conferida nao e
  refeita; antes do reset da para desistir (pede APAGAR TUDO de novo; desistir religa a loja e limpa o estado, a copia
  fica); reset interrompido deixa a loja desligada e rodar de novo refaz o reset a partir do manter.json (o reset e
  idempotente); outro tipo com troca em andamento e recusado. `--simular`/`-Simular` mostra aviso, conferencia e plano.
  Trava: a do instalador (`~/.ncommerce-docker/instalador.lock`, mutex `Global\NCommerceInstalador`).
- Desinstaladores alinhados: o Linux agora tambem apaga `Documentos/ncommerce/plugins` (ja vai na copia), o LEIA-ME ao
  lado e a pasta de cima se ficar vazia; pasta de plugins fora do lugar padrao fica na lista "remova a mao".
- Testes: `tests/run.sh trocar_tipo` (Docker + nativo; fakes novos: `tests/fake/troca_rake.sh`, `bundle`, `compose
  run`, banco temporario e contagens no `mysql`) e `tests/windows/trocar_tipo.Tests.ps1`. Nada rodou num Linux ou
  Windows de verdade, nem contra uma API real (o rake e de mentira nos testes; as tarefas tem specs proprias na API).

## Respostas da revisão geral (branch `v2-respostas-revisao`, 23/11)
- R17: mensagem de bloqueio da troca de tipo cita os pedidos online.
- R18: `ncommerce-docker-startup.bat` com `control\pausa` sobe só mysql e redis e avisa da troca em andamento.
- R19: `Protect-NcBackupDir` (icacls por SID: Administradores e SYSTEM, sem herança) na pasta da cópia da troca de tipo
  e do desinstalador; pen drive sem permissões só avisa.
- R20: atualizador (Linux e Windows) copia o banco também sem o container da api (liga só o mysql se estiver parado) e
  guarda sempre a primeira cópia da série de tentativas (`backups/.serie`, Windows `.serie-<rótulo>`) além das 3 mais
  novas; a série termina quando a atualização dá certo (ou fica em teste).

## Troca de computador (branch `troca-pc`, 2026-11-29)

Contrato: `~/Codigos/NCommerce/TROCA-PC-CONTRATO.md`. O resgate (`POST /install/redeem`) pode trazer
`backup_passwords` (6 primeiros caracteres de tokens anteriores da empresa). O zip de backup (do mestre, de
`--backup`/`-Backup` ou arrastado) abre com o token atual e, se nao abrir, com cada senha da lista, na ordem.
Resposta sem a lista (mestre antigo) = so o token, como antes. Formato do backup e backup.sh sem mudanca.
- Linux: `zip_password_for` tenta as senhas com `UNZIP="-Psenha" unzip -tqq` (a senha vai pelo ambiente, nao
  pela linha de comando do ps; "-P" grudado tambem serve para senha que comeca com "-"). A restauracao usa a
  senha que abriu. Lista filtrada para `[A-Za-z0-9_-]{1,64}`; limpa no fim junto com o token.
- Windows: `Get-BackupZipPasswords` + `Find-BackupZipPassword` na lib (conferencia ZipCrypto com cada senha);
  `Get-BackupZipProblem` aceita a lista como 3o parametro. A abertura no container (`Expand-BackupInApi`) manda
  as senhas pela entrada do `docker compose exec` (`Invoke-ComposeExecInput`) e o sh do container passa ao
  unzip por `UNZIP`. Antes, o `unzip -P` mostrava a senha na linha de comando do docker.exe.
- Testes novos: grupo `senhas` em tests/suite.sh (knob `backup_passwords` no mestre de mentira; unzip espiao que
  confere que nenhuma senha aparece na linha de comando) e Pester em lib/installer.Tests.ps1.
  Rodada: Linux 449 + guarda 31, 0 erradas; Windows: analise 0 problemas, Pester 123, 0 falhas.
  Nao rodado num Windows nem num Ubuntu de verdade.
