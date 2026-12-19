# Contas locais de mentira para os testes: uma conta e um arquivo em /fake/win/users (conteudo = descricao).
function Get-LocalUser {
    [CmdletBinding()]
    param([string]$Name)
    $f = Join-Path "/fake/win/users" $Name
    if (Test-Path -LiteralPath $f) { return [pscustomobject]@{ Name = $Name; Description = "$(Get-Content -Raw -LiteralPath $f)" } }
    Write-Error "User $Name was not found."
}

function Remove-LocalUser {
    [CmdletBinding()]
    param([string]$Name)
    [IO.File]::AppendAllText("/fake/calls.log", "Remove-LocalUser $Name`n")
    Remove-Item -LiteralPath (Join-Path "/fake/win/users" $Name) -Force
}
