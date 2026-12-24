# Microsoft Store へ出す .msixupload を作る
# 例: pwsh winui/tools/store-package.ps1
#     pwsh winui/tools/store-package.ps1 -Trial   # 仮の ID と番号のまま、作れるかだけを試す
param([string]$Output = (Join-Path $PSScriptRoot '../Imanage/bin/store'), [switch]$Trial)
$ErrorActionPreference = 'Stop'
$project = Resolve-Path (Join-Path $PSScriptRoot '../Imanage/Imanage.csproj')
$folder = Split-Path $project
$identity = ([xml](Get-Content (Join-Path $folder 'Package.appxmanifest') -Raw)).Package.Identity
$version = ([xml](Get-Content $project -Raw)).Project.PropertyGroup.Version | Where-Object { $_ }

# Store は先頭が 0 の番号を受け付けないので、パッケージの番号は先頭に 1 を足す（0.2.0 → 1.2.0.0）
$v = [version]$version
$expected = "$($v.Major + 1).$($v.Minor).$($v.Build).0"
if ($identity.Version -ne $expected) { throw "番号が揃っていません: Imanage.csproj が $version なら、Package.appxmanifest は $expected（いまは $($identity.Version)）" }
$problems = @()
if ($identity.Name -eq 'imanage.dev' -or $identity.Publisher -eq 'CN=imanage-dev') { $problems += 'ID が仮のままです。Partner Center の値を Package.appxmanifest に写してください' }
if ($problems) {
    if (-not $Trial) { throw ($problems -join "`n") }
    $problems | ForEach-Object { Write-Warning $_ }
}

# dotnet では、最後に .msixupload へまとめるところで失敗する。Visual Studio の MSBuild を使う
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$msbuild = & $vswhere -latest -prerelease -find 'MSBuild/**/Bin/amd64/MSBuild.exe' | Select-Object -First 1
if (-not $msbuild) { throw 'Visual Studio の MSBuild が見つかりません' }
$Output = [IO.Path]::GetFullPath($Output)
& $msbuild $project /restore /t:Publish /p:Configuration=Release /p:Platform=x64 /p:GenerateAppxPackageOnBuild=true `
    /p:UapAppxPackageBuildMode=StoreUpload /p:AppxBundle=Never "/p:AppxPackageDir=$Output/" /v:q /nologo
if ($LASTEXITCODE) { throw "パッケージを作れませんでした（$LASTEXITCODE）" }
Get-ChildItem $Output -Recurse -Include "*_$($identity.Version)_*.msixupload", "*_$($identity.Version)_*.msix" | ForEach-Object { '{0}  {1:N0} MB' -f $_.FullName, ($_.Length / 1MB) }
