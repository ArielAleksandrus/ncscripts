# Testes do windows/usb-printers.ps1: so as funcoes, com um Windows de mentira em memoria.

BeforeAll {
    $file = Join-Path $PSScriptRoot "../../windows/usb-printers.ps1"
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
    foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
        . ([scriptblock]::Create($f.Extent.Text.Replace('$PSScriptRoot', '$script:dir')))
    }
    function New-Queue($Name, $Port, $Status = "Normal", $Share = "", $Comment = "") {
        [pscustomobject]@{ Name = $Name; PortName = $Port; PrinterStatus = $Status; Shared = [bool]$Share; ShareName = $Share; Comment = $Comment; DriverName = "x" }
    }
    function Read-List {
        Share-UsbPrinters | Out-Null
        Write-PrinterList
        [IO.File]::ReadAllLines((Join-Path $script:dir "host/usb_printers"))
    }
    function New-Device($Id, $Name) { [pscustomobject]@{ InstanceId = $Id; FriendlyName = $Name } }
    function Get-Printer($Name) { $script:queues | Where-Object { -not $Name -or $_.Name -eq $Name } }
    function Get-PnpDevice { [CmdletBinding()] param([switch]$PresentOnly) if ($script:pnpFails) { throw "sem PnP" }; $script:devices }
    function Get-PrinterDriver { [CmdletBinding()] param($Name) $Name }
    function Get-CimInstance { [CmdletBinding()] param($ClassName, $Filter) [pscustomobject]@{ WorkOffline = $false } }
    function Add-Printer($Name, $DriverName, $PortName, $Comment) { $script:queues += New-Queue $Name $PortName "Normal" "" $Comment }
    function Set-Printer($Name, $Shared, $ShareName, $PortName) {
        $q = Get-Printer -Name $Name
        if ($ShareName) { $q.Shared = $true; $q.ShareName = $ShareName }
        if ($PortName) { $q.PortName = $PortName }
    }
}

Describe "impressoras USB do Windows" {
    BeforeEach {
        $script:pnpFails = $false
        $script:epson = New-Device 'USBPRINT\EPSONTM-T20\7&206431C&0&USB005' "EPSON TM-T20 Receipt5"
        $script:devices = @($script:epson)
        $script:queues = @()
        # O script grava ao lado dele; no teste, numa pasta gravavel.
        $script:dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString("N"))
    }

    It "a Epson na porta propria ganha fila, e as filas em exclusao somem (caso real)" {
        $script:queues = @((New-Queue "ELGIN i8" "USB001" "Error, PendingDeletion" "ELGINi8"),
            (New-Queue "EPSON TM-T20 totem" "USB001" "Error, PendingDeletion" "totem"),
            (New-Queue "EPSON TM-T20 Receipt (1)" "ESDPRT002"))
        $lines = @(Read-List)
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match "^EPSONTMT20Receipt5NCommerce`tEPSON TM-T20 Receipt5 NCommerce`t.*`tTrue$"
        @(Read-List).Count | Should -Be 1
        $script:queues.Count | Should -Be 4
    }

    It "a fila que ja existe na porta viva e usada, sem criar outra" {
        $script:queues = @((New-Queue "ELGIN i9" "USB005" "Normal" "ELGINi9"))
        $lines = @(Read-List)
        $lines.Count | Should -Be 1
        $script:queues.Count | Should -Be 1
    }

    It "mudou de porta USB: a fila vai junto com o mesmo compartilhamento" {
        Read-List | Out-Null
        $script:devices = @(New-Device 'USBPRINT\EPSONTM-T20\7&99&0&USB006' "EPSON TM-T20 Receipt5")
        $lines = @(Read-List)
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match "^EPSONTMT20Receipt5NCommerce`t.*`tTrue$"
        $script:queues[0].PortName | Should -Be "USB006"
    }

    It "duas iguais: uma fila para cada" {
        $script:devices += New-Device 'USBPRINT\EPSONTM-T20\7&99&0&USB006' "EPSON TM-T20 Receipt5"
        @(Read-List).Count | Should -Be 2
        @($script:queues.PortName) | Should -Be @("USB005", "USB006")
    }

    It "desligada fica na lista como desconectada" {
        Read-List | Out-Null
        $script:devices = @()
        @(Read-List)[0] | Should -Match "`tFalse$"
    }

    It "sem resposta do PnP nao cria nem esconde nada" {
        $script:pnpFails = $true
        $script:queues = @((New-Queue "ELGIN i9" "USB001" "Normal" "ELGINi9"))
        @(Read-List)[0] | Should -Match "`tTrue$"
        $script:queues.Count | Should -Be 1
    }

    It "plugou no meio do ciclo: a lista muda sem esperar o proximo" {
        $script:devices = @()
        $script:waits = 0
        function Wait-DeviceChange { $script:waits++; $script:devices = @($script:epson); return ($script:waits -eq 1) }
        Sync-UntilNextCycle 60
        $script:waits | Should -Be 2
        [IO.File]::ReadAllLines((Join-Path $script:dir "host/usb_printers"))[0] | Should -Match "`tTrue$"
    }
}
