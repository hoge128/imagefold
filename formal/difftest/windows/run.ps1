# 差分テスト（Windows 版）: Lean モデルの期待値と、Windows 版の実コード（winui/Imanage.Core）の結果を突き合わせる。
# 使い方: pwsh formal/difftest/windows/run.ps1 <作業フォルダ>   （Lean の lake、.NET SDK、Python が要る）
# 作業フォルダの中に使い捨てのファイルを作る。ゴミ箱もその中で代用し、本物は使わない。
param([Parameter(Mandatory)][string]$Work)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$env:PYTHONUTF8 = 1
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$formal = Resolve-Path "$PSScriptRoot/../.."
$run = (New-Item -ItemType Directory -Force (Join-Path $Work (Get-Date -Format 'yyyyMMdd-HHmmss'))).FullName

Push-Location $formal
try { lake build diffgen | Out-Null } finally { Pop-Location }
dotnet build "$PSScriptRoot/DiffDriver.csproj" -c Release -v q | Out-Null
$gen = "$formal/.lake/build/bin/diffgen.exe"
$driver = "$PSScriptRoot/bin/Release/net10.0-windows/DiffDriver.exe"

$suites = @(
    @{ Name = 'files'; Mode = 'files'; Gen = @('3000') }
    @{ Name = 'fold'; Mode = 'files'; Gen = @('fold', '3000') }
    @{ Name = 'names'; Mode = 'names'; Gen = @('names') }
)
$suites | ForEach-Object -Parallel {
    $PSNativeCommandUseErrorActionPreference = $true
    $ErrorActionPreference = 'Stop'
    $base = "$using:run/$($_.Name)"
    $genArgs = $_.Gen
    cmd /c "`"$using:gen`" $genArgs > `"$base.txt`""
    & $using:driver $_.Mode "$base-work" "$base.txt" "$base-out.txt"
}

$bad = 0
foreach ($s in 'files', 'fold') {
    "== $s"
    [string[]]$cmp = "$formal/difftest/cmp.py", "$run/$s.txt", "$run/$s-out.txt"
    if ($s -eq 'fold') { $cmp += '--fold' }
    $text = @(python $cmp)
    $text
    # 途中で終わった結果を「不一致なし」と取り違えないよう、件数も確かめる
    $n = [IO.File]::ReadAllLines("$run/$s.txt").Count
    if ($text[0] -ne "比較 $n 件 / 不一致 0 件") { $bad++ }
}
'== names（フォルダ名の無害化）'
$want = [IO.File]::ReadAllLines("$run/names.txt"); $got = [IO.File]::ReadAllLines("$run/names-out.txt")
$diff = @(Compare-Object $want $got -SyncWindow 0)
"比較 $($got.Count) 件 / 不一致 $(($diff | Where-Object SideIndicator -eq '=>').Count) 件"
if ($diff.Count -gt 0 -or $want.Count -ne $got.Count) { $diff | Select-Object -First 10; $bad++ }
if ($bad) { exit 1 }
