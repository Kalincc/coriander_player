param(
    [Parameter(Mandatory)][string] $Tag,
    [string] $OutputDirectory = 'dist'
)

$ErrorActionPreference = 'Stop'

$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'release_helpers.ps1')

function Assert-RepositoryChildPath {
    param([Parameter(Mandatory)][string] $Path)

    $resolved = [IO.Path]::GetFullPath($Path)
    $prefix = $repositoryRoot.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Release path must remain below the repository root: $resolved"
    }
    return $resolved
}

function Invoke-Checked {
    param(
        [Parameter(Mandatory)][string] $Command,
        [Parameter(ValueFromRemainingArguments)][string[]] $Arguments
    )

    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code $LASTEXITCODE`: $Command $($Arguments -join ' ')"
    }
}

function Reset-Directory {
    param([Parameter(Mandatory)][string] $Path)

    $safePath = Assert-RepositoryChildPath $Path
    if (Test-Path -LiteralPath $safePath) {
        Remove-Item -LiteralPath $safePath -Recurse -Force
    }
    New-Item -ItemType Directory -Path $safePath -Force | Out-Null
    return $safePath
}

$version = ConvertFrom-ForkReleaseTag $Tag
$pubspecMatch = Select-String -LiteralPath (Join-Path $repositoryRoot 'pubspec.yaml') -Pattern '^version:\s*(\S+)' | Select-Object -First 1
if ($null -eq $pubspecMatch) {
    throw 'pubspec.yaml does not contain a version field.'
}
$pubspecVersion = $pubspecMatch.Matches[0].Groups[1].Value
if ($pubspecVersion -ne $version) {
    throw "Tag version '$version' does not match pubspec version '$pubspecVersion'."
}

$workRoot = Reset-Directory (Join-Path $repositoryRoot 'build\release-work')
$outputRootCandidate = if ([IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory
}
else {
    Join-Path $repositoryRoot $OutputDirectory
}
$outputRoot = Reset-Directory $outputRootCandidate
$stageRoot = Join-Path $outputRoot 'stage\Coriander Player'
New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

Push-Location $repositoryRoot
try {
    Invoke-Checked 'flutter' 'pub' 'get'
    Invoke-Checked 'flutter' 'build' 'windows' '--release'
}
finally {
    Pop-Location
}

$playerRelease = Join-Path $repositoryRoot 'build\windows\x64\runner\Release'
if (-not (Test-Path -LiteralPath $playerRelease -PathType Container)) {
    throw "Player Release directory not found: $playerRelease"
}
Copy-Item -Path (Join-Path $playerRelease '*') -Destination $stageRoot -Recurse -Force
Compress-ReleaseIconFonts -Project $repositoryRoot -Bundle $stageRoot
Invoke-Checked 'dart' 'compile' 'exe' (Join-Path $repositoryRoot 'tool\update_handoff.dart') '-o' (Join-Path $stageRoot 'coriander_update_handoff.exe')

$desktopLyricSource = Join-Path $workRoot 'desktop_lyric-src'
Invoke-Checked 'git' 'clone' '--no-checkout' 'https://github.com/Ferry-200/desktop_lyric.git' $desktopLyricSource
Invoke-Checked 'git' '-C' $desktopLyricSource 'fetch' '--depth' '1' 'origin' '536be8df55c80a7fdf7cc20f603d3fc76a732821'
Invoke-Checked 'git' '-C' $desktopLyricSource 'checkout' '--detach' 'FETCH_HEAD'
Invoke-Checked 'powershell' '-NoProfile' '-ExecutionPolicy' 'Bypass' '-File' `
    (Join-Path $repositoryRoot 'scripts\patch_desktop_lyric_protocol.ps1') `
    '-Path' $desktopLyricSource

Invoke-Checked 'powershell' '-NoProfile' '-ExecutionPolicy' 'Bypass' '-File' `
    (Join-Path $repositoryRoot 'scripts\patch_desktop_lyric_runtime.ps1') `
    '-Path' $desktopLyricSource

Push-Location $desktopLyricSource
try {
    Invoke-Checked 'flutter' 'pub' 'get'
    Invoke-Checked 'flutter' 'build' 'windows' '--release'
}
finally {
    Pop-Location
}

$desktopLyricRelease = Join-Path $desktopLyricSource 'build\windows\x64\runner\Release'
if (-not (Test-Path -LiteralPath $desktopLyricRelease -PathType Container)) {
    throw "Desktop lyric Release directory not found: $desktopLyricRelease"
}
Copy-DesktopLyricBundle -Source $desktopLyricRelease -Root $stageRoot
Compress-ReleaseIconFonts -Project $desktopLyricSource -Bundle (Join-Path $stageRoot 'desktop_lyric')

$bassArchives = @(
    @{ Name = 'bass24.zip'; Url = 'https://www.un4seen.com/files/bass24.zip'; Sha256 = '3A03EC9A33D0F4F9D167660DA51C8BB1432E8977496995455AB137277D69636E' },
    @{ Name = 'bassape24.zip'; Url = 'https://www.un4seen.com/files/bassape24.zip'; Sha256 = '39AED2E9AC240253DE0ECA37D261715B85CC7937504447083E2ED6690256B770' },
    @{ Name = 'bassdsd24.zip'; Url = 'https://www.un4seen.com/files/bassdsd24.zip'; Sha256 = '9E77EF048FA9BED4466A62B61CD5781CEB932FA8BEB2E144306DCA46CCDE445F' },
    @{ Name = 'bassflac24.zip'; Url = 'https://www.un4seen.com/files/bassflac24.zip'; Sha256 = '147280210F62A80E52094E1822E73A16FD3B1A8C9C857C24DCCA7DCFCB4FFA14' },
    @{ Name = 'bassmidi24.zip'; Url = 'https://www.un4seen.com/files/bassmidi24.zip'; Sha256 = '317EC770D71266B5294543D7C87CBBB39ABA38BC8BC623AF518A96C670392234' },
    @{ Name = 'bassopus24.zip'; Url = 'https://www.un4seen.com/files/bassopus24.zip'; Sha256 = 'FBF00BBC186ACB7F9DCF9E0EA2AE0109741074082F2D4D3AA38C2D603942C7C7' },
    @{ Name = 'basswv24.zip'; Url = 'https://www.un4seen.com/files/basswv24.zip'; Sha256 = '813801639BB140FA8F6BAA8AA03AEAC47225E1E876FE943367F91C38F79C1ECA' },
    @{ Name = 'basswasapi24.zip'; Url = 'https://www.un4seen.com/files/basswasapi24.zip'; Sha256 = '74B754A925FEDED1DDD6B8B7B1A37BDC9B185E86ABEBDD46B1A7E0FF67815779' }
)

$bassDownloadRoot = Join-Path $workRoot 'bass'
$bassTarget = Join-Path $stageRoot 'BASS'
New-Item -ItemType Directory -Path $bassDownloadRoot, $bassTarget -Force | Out-Null
foreach ($archive in $bassArchives) {
    $archivePath = Join-Path $bassDownloadRoot $archive.Name
    Invoke-WebRequest -Uri $archive.Url -OutFile $archivePath
    Assert-FileSha256 $archivePath $archive.Sha256

    $extractRoot = Join-Path $bassDownloadRoot ([IO.Path]::GetFileNameWithoutExtension($archive.Name))
    Expand-Archive -LiteralPath $archivePath -DestinationPath $extractRoot -Force
    $x64Directory = Join-Path $extractRoot 'x64'
    $dlls = @(Get-ChildItem -LiteralPath $x64Directory -Filter '*.dll' -File)
    if ($dlls.Count -eq 0) {
        throw "No x64 DLL found in $($archive.Name)."
    }
    Copy-Item -LiteralPath $dlls.FullName -Destination $bassTarget -Force
}

Assert-ReleaseLayout $stageRoot

$zipPath = Join-Path $outputRoot "Coriander.Player.$version.Portable.zip"
Compress-Archive -Path (Join-Path $stageRoot '*') -DestinationPath $zipPath -CompressionLevel Optimal

Write-Output "VERSION=$version"
Write-Output "STAGE_DIR=$stageRoot"
Write-Output "ZIP_PATH=$zipPath"
