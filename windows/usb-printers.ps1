# Impressora USB no Windows. O Docker Desktop nao ve USB, entao o CUPS do container
# imprime por LPD na impressora compartilhada deste Windows.
# Instala o driver (opcional), liga o servico LPD, abre a 515 e compartilha as impressoras USB.
# Rode como admin. Impressora plugada depois: a tarefa "NCommerce Impressoras USB" roda
# este script com -Sincronizar (compartilha e atualiza a lista) quando o Windows cria uma
# impressora, ao ligar o PC e a cada 2 minutos. No mesmo ciclo roda o net-check.ps1.
# No CUPS do container: lpd://host.docker.internal/<compartilhamento>, com o PPD Elgin ou Bematech.
# O CUPS manda os dados prontos para a impressora; o Windows so repassa.

param([switch]$Sincronizar)

$ErrorActionPreference = "Stop"

$TaskName = "NCommerce Impressoras USB"
$DriverDir = Join-Path $PSScriptRoot "drivers"

# Inno Setup da Bematech. O mesmo driver serve para MP-4200 TH/ADV, Elgin i9 e Epson T20,
# e abre a tela da Bematech para escolher modelo e porta.
function Install-PrinterDriver {
    $setup = Join-Path $DriverDir "bematech-mp4200-th-adv-spooler-x64-5.0.04.exe"
    if (-not (Test-Path $setup)) { return }
    Write-Host ""
    Write-Host "Driver da impressora USB (Bematech MP-4200, Elgin i9 ou Epson T20)."
    Write-Host "Deixe a impressora ligada e plugada."
    $answer = (Read-Host "Instalar o driver? [S/n] (n se ele ja esta instalado)").Trim()
    if ($answer -match "^[nN]") { return }
    Write-Host "Na tela da Bematech, escolha o modelo e a porta USB."
    $proc = Start-Process -FilePath $setup -ArgumentList "/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART" -Wait -PassThru
    if ($proc.ExitCode -ne 0) {
        Write-Host "O instalador do driver terminou com codigo $($proc.ExitCode)."
    }
    # O Windows leva alguns segundos para criar a impressora depois do driver.
    Start-Sleep -Seconds 10
}

function Enable-LpdService {
    $feature = Get-WindowsOptionalFeature -Online -FeatureName "Printing-Foundation-LPDPrintService"
    if (-not $feature) {
        Write-Host "Este Windows nao oferece o Servico LPD."
        return $false
    }
    if ($feature.State -ne "Enabled") {
        Write-Host "Ligando o Servico LPD do Windows..."
        Enable-WindowsOptionalFeature -Online -FeatureName "Printing-Foundation-LPDPrintService" -All -NoRestart | Out-Null
    }
    Set-Service -Name LPDSVC -StartupType Automatic
    Start-Service LPDSVC

    # LocalSubnet cobre a rede da loja e a rede virtual do WSL, de onde vem o container.
    $name = "NCommerce LPD 515"
    if (-not (Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName $name -Direction Inbound -Protocol TCP -LocalPort 515 -RemoteAddress LocalSubnet -Action Allow | Out-Null
    }
    return $true
}

function Get-FreeShareName([string]$PrinterName) {
    $base = ($PrinterName -replace "[^A-Za-z0-9]", "")
    if (-not $base) { $base = "impressora" }
    if ($base.Length -gt 40) { $base = $base.Substring(0, 40) }
    $taken = @(Get-Printer | Where-Object { $_.Shared } | ForEach-Object { $_.ShareName })
    $name = $base
    $i = 2
    while ($taken -contains $name) {
        $name = "$base$i"
        $i++
    }
    return $name
}

# As impressoras plugadas agora: porta (USB005) e modelo. O Windows guarda filas e portas
# de impressoras antigas; so o aparelho presente diz qual porta esta viva.
# $null = este Windows nao respondeu (nesse caso nada e escondido, criado nem movido).
function Get-ConnectedUsbPrinters {
    try {
        $devices = @(Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { $_.InstanceId -match '^USBPRINT\\' })
    } catch {
        return $null
    }
    $found = @()
    foreach ($d in $devices) {
        if ($d.InstanceId -match '^USBPRINT\\([^\\]+)\\.*&(USB\d+)$') {
            $model = $Matches[1]
            $port = $Matches[2]
            $label = "$($d.FriendlyName)".Trim()
            if (-not $label) { $label = $model }
            $found += [pscustomobject]@{ Port = $port; Model = $model; Label = $label }
        }
    }
    return , $found
}

# Fila USB que ainda vale: a que esta sendo excluida fica presa no Windows enquanto tiver
# trabalho antigo, e nao imprime mais.
function Get-LiveUsbQueues {
    return @(Get-Printer | Where-Object { $_.PortName -like "USB*" -and "$($_.PrinterStatus)" -notmatch "PendingDeletion" })
}

# Impressora plugada sem fila na porta USB dela (o driver da Epson, por exemplo, usa uma porta
# propria, ESDPRT): cria a fila que o NCommerce usa. O driver Generic / Text Only so repassa.
# O comentario marca as filas criadas aqui: se a impressora mudar de porta USB, a fila vai
# junto com o mesmo compartilhamento, e o NCommerce continua imprimindo.
function Sync-ConnectedQueues($Connected) {
    if ($null -eq $Connected) { return }
    $ports = @($Connected | ForEach-Object { $_.Port })
    foreach ($device in $Connected) {
        try {
            $queues = @(Get-LiveUsbQueues)
            if (@($queues | Where-Object { $_.PortName -eq $device.Port }).Count -gt 0) { continue }
            $mark = "NCommerce USB: $($device.Model)"
            $mine = @($queues | Where-Object { $_.Comment -eq $mark })
            $same = @($Connected | Where-Object { $_.Model -eq $device.Model })
            # Com duas iguais nao da para saber qual mudou de porta: cria outra fila.
            if ($mine.Count -eq 1 -and $same.Count -eq 1 -and $ports -notcontains $mine[0].PortName) {
                Set-Printer -Name $mine[0].Name -PortName $device.Port
                continue
            }
            $driver = "Generic / Text Only"
            if (-not (Get-PrinterDriver -Name $driver -ErrorAction SilentlyContinue)) { Add-PrinterDriver -Name $driver }
            $base = ("$($device.Label)" -replace '[\\,!]', ' ').Trim() + " NCommerce"
            $taken = @(Get-Printer | ForEach-Object { $_.Name })
            $name = $base
            $i = 2
            while ($taken -contains $name) {
                $name = "$base $i"
                $i++
            }
            Add-Printer -Name $name -DriverName $driver -PortName $device.Port -Comment $mark
        } catch {
            Write-Host "Nao consegui preparar a impressora da porta $($device.Port): $($_.Exception.Message)"
        }
    }
}

function Share-UsbPrinters {
    Sync-ConnectedQueues (Get-ConnectedUsbPrinters)
    $printers = @(Get-LiveUsbQueues)
    if (-not $printers) {
        Write-Host "Nenhuma impressora USB instalada no Windows."
        Write-Host "Instale o driver do fabricante, plugue a impressora e rode este script de novo."
        return @()
    }
    $uris = @()
    foreach ($p in $printers) {
        if (-not $p.Shared) {
            Set-Printer -Name $p.Name -Shared $true -ShareName (Get-FreeShareName $p.Name)
            $p = Get-Printer -Name $p.Name
        }
        $uris += "  $($p.Name): lpd://host.docker.internal/$([uri]::EscapeDataString($p.ShareName))"
    }
    return $uris
}

# O CUPS do container le esta lista (backend winusb) e mostra cada impressora em
# "Impressoras locais", com o driver ja escolhido. O chat de suporte le o status
# para dizer se a impressora USB esta desligada ou com o cabo solto. Uma linha por
# impressora: compartilhamento<TAB>nome<TAB>driver<TAB>status<TAB>offline<TAB>hora<TAB>conectada.
# A desconectada (conectada = False) fica na lista para o chat; a tela de instalar nao mostra.
function Write-PrinterList {
    $hostDir = Join-Path $PSScriptRoot "host"
    New-Item -ItemType Directory -Force -Path $hostDir | Out-Null
    $now = Get-Date -Format o
    $connected = Get-ConnectedUsbPrinters
    $ports = @($connected | ForEach-Object { $_.Port })
    $lines = @(Get-LiveUsbQueues | Where-Object { $_.Shared } |
        ForEach-Object {
            $wmi = Get-CimInstance Win32_Printer -Filter "Name='$($_.Name -replace "'", "''")'" -ErrorAction SilentlyContinue
            $present = ($null -eq $connected) -or ($ports -contains $_.PortName)
            "$($_.ShareName)`t$($_.Name)`t$($_.DriverName)`t$($_.PrinterStatus)`t$([bool]$wmi.WorkOffline)`t$now`t$present"
        })
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText((Join-Path $hostDir "usb_printers"), (($lines | ForEach-Object { "$_`n" }) -join ""), $utf8)
}

# Roda como SYSTEM, que pode compartilhar impressora sem ninguem logado como admin.
# O evento 300 do PrintService (impressora criada) so e gravado com o log ligado.
function Register-SyncTask {
    & wevtutil.exe set-log Microsoft-Windows-PrintService/Operational /enabled:true | Out-Null
    $script = Join-Path $PSScriptRoot "usb-printers.ps1"
    $action = New-ScheduledTaskAction -Execute "powershell.exe" `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`" -Sincronizar"
    $added = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler |
        New-CimInstance -ClientOnly
    $added.Enabled = $true
    $added.Subscription = '<QueryList><Query Id="0" Path="Microsoft-Windows-PrintService/Operational"><Select Path="Microsoft-Windows-PrintService/Operational">*[System[EventID=300]]</Select></Query></QueryList>'
    # A cada 2 minutos: compartilha impressora nova e atualiza o status lido pelo chat.
    $every2 = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 2)
    $boot = New-ScheduledTaskTrigger -AtStartup
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
    $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($added, $every2, $boot) `
        -Settings $settings -Principal $principal -Force | Out-Null
}

# Instalacoes antigas registraram a tarefa a cada 5 minutos. Rodando como SYSTEM, a
# propria tarefa passa para o intervalo atual; o atalho "Atualizar NCommerce" so
# troca este arquivo e nao precisa de admin.
function Update-SyncTaskInterval {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $task) { return }
    $stale = @($task.Triggers | Where-Object { $_.Repetition.Interval -and $_.Repetition.Interval -ne "PT2M" })
    if ($stale.Count -eq 0) { return }
    foreach ($t in $stale) { $t.Repetition.Interval = "PT2M" }
    Set-ScheduledTask -TaskName $TaskName -Trigger $task.Triggers | Out-Null
}

# O mesmo ciclo de 2 minutos procura conflito de IP na rede (host\net_check, lido pelo chat).
function Invoke-NetCheck {
    $script = Join-Path $PSScriptRoot "net-check.ps1"
    if (Test-Path $script) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script $PSScriptRoot | Out-Null
    }
}

# Espera o Windows avisar que um aparelho foi plugado ou tirado. $false = acabou o tempo.
# Plugar gera varios avisos: junta os que chegam nos 3 segundos seguintes.
function Wait-DeviceChange([int]$Seconds) {
    $source = "NCommerceUsb"
    if (-not (Get-EventSubscriber -SourceIdentifier $source -ErrorAction SilentlyContinue)) {
        # 2 = chegou, 3 = saiu.
        Register-CimIndicationEvent -Query "SELECT * FROM Win32_DeviceChangeEvent WHERE EventType = 2 OR EventType = 3" -SourceIdentifier $source | Out-Null
    }
    if (-not (Wait-Event -SourceIdentifier $source -Timeout $Seconds)) { return $false }
    Start-Sleep -Seconds 3
    Get-Event -SourceIdentifier $source -ErrorAction SilentlyContinue | Remove-Event
    return $true
}

# Atualiza a lista e fica de olho ate perto do proximo ciclo da tarefa (2 minutos), para a
# impressora aparecer na tela segundos depois de plugada.
function Sync-UntilNextCycle([int]$Seconds) {
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    Share-UsbPrinters | Out-Null
    Write-PrinterList
    while ($true) {
        $left = $Seconds - [int]$watch.Elapsed.TotalSeconds
        if ($left -lt 1) { return }
        if (-not (Wait-DeviceChange $left)) { return }
        Share-UsbPrinters | Out-Null
        Write-PrinterList
    }
}

if ($Sincronizar) {
    # A tarefa e encerrada aos 2 minutos: o tempo gasto aqui sai do tempo de espera.
    $start = [System.Diagnostics.Stopwatch]::StartNew()
    try { Update-SyncTaskInterval } catch { }
    try { Invoke-NetCheck } catch { }
    try {
        Sync-UntilNextCycle ([math]::Max(0, 100 - [int]$start.Elapsed.TotalSeconds))
    } catch {
        exit 1
    }
    exit 0
}

try {
    Install-PrinterDriver
    if (-not (Enable-LpdService)) { exit 1 }
    $uris = Share-UsbPrinters
    Write-PrinterList
    Register-SyncTask
    try { Invoke-NetCheck } catch { }
    if ($uris) {
        Write-Host "Impressoras USB que aparecem no CUPS em Impressoras locais:"
        $uris | ForEach-Object { Write-Host $_ }
    }
} catch {
    Write-Host "Nao consegui preparar a impressora USB: $($_.Exception.Message)"
    exit 1
}
