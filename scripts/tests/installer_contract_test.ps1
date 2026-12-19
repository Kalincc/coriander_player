$ErrorActionPreference = 'Stop'

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$installerPath = Join-Path $repositoryRoot 'installer\coriander_player.iss'
$content = Get-Content -LiteralPath $installerPath -Raw

$requiredPatterns = @(
    'AppId={{B1A7B3E9-42C5-4AE5-8B3D-79078C73D4F2}',
    'PrivilegesRequired=lowest',
    'CORIANDERAPPUPDATE',
    'Check: IsAppUpdate'
)

foreach ($pattern in $requiredPatterns) {
    if (-not $content.Contains($pattern)) {
        throw "Installer contract is missing '$pattern'."
    }
}

$runSection = [regex]::Match($content, '(?ms)^\[Run\].*?(?=^\[|\z)').Value
if (-not $runSection.Contains('skipifsilent')) {
    throw 'The normal post-install launch must retain skipifsilent.'
}
if (-not $runSection.Contains('Check: IsAppUpdate')) {
    throw 'The update-only relaunch entry is missing.'
}

# The update must reclaim the old runtime without deleting other lyric assets.
$cleanup = [regex]::Match($content, '(?ms)^\[InstallDelete\].*?(?=^\[|\z)').Value
$actual = @($cleanup -split '\r?\n' | Where-Object { $_ -match '^Type:' })
$expected = @(
    'desktop_lyric.exe',
    'flutter_windows.dll',
    'data\icudtl.dat',
    'window_manager_plugin.dll',
    'screen_retriever_plugin.dll'
) | ForEach-Object { 'Type: files; Name: "{app}\desktop_lyric\' + $_ + '"' }
if (!$actual.Count -or (Compare-Object $expected $actual)) {
    throw 'Legacy cleanup must target only the obsolete desktop lyric files.'
}

Write-Output 'installer_contract_test: PASS'
