$ErrorActionPreference = 'Stop'

function ConvertFrom-ForkReleaseTag {
    param([Parameter(Mandatory)][string] $Tag)

    $match = [regex]::Match(
        $Tag,
        '^v(?<version>\d+\.\d+\.\d+-kalin\.\d+)$'
    )
    if (-not $match.Success) {
        throw "Invalid release tag '$Tag'. Expected v<major>.<minor>.<patch>-kalin.<revision>."
    }
    return $match.Groups['version'].Value
}

function Assert-FileSha256 {
    param(
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $Expected
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "File not found for SHA-256 verification: $Path"
    }
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToUpperInvariant()
    $normalizedExpected = $Expected.ToUpperInvariant()
    if ($actual -ne $normalizedExpected) {
        throw "SHA-256 mismatch for '$Path'. Expected $normalizedExpected, got $actual."
    }
}

function Invoke-ProcessAndWait {
    param(
        [Parameter(Mandatory)][string] $FilePath,
        [string[]] $ArgumentList = @()
    )

    $startProcessArguments = @{
        FilePath = $FilePath
        ArgumentList = $ArgumentList
        Wait = $true
        PassThru = $true
    }
    $process = Start-Process @startProcessArguments
    if ($process.ExitCode -ne 0) {
        throw "Process '$FilePath' exited with code $($process.ExitCode)."
    }
}

# Flutter Windows does not reliably pass TREE_SHAKE_ICONS to the asset build.
# Use the pinned SDK's own tools, only on copies in the staging directory.
function Compress-ReleaseIconFonts {
    param(
        [Parameter(Mandatory)][string] $Project,
        [Parameter(Mandatory)][string] $Bundle
    )
    $id = (Get-Content -LiteralPath (Join-Path $Project 'build\.last_build_id') -Raw).Trim()
    if ($id -notmatch '^[a-f0-9]{32}$') { throw 'Invalid Flutter build ID' }
    $build = Join-Path $Project ".dart_tool\flutter_build\$id"
    $aotHash = (Get-FileHash -LiteralPath (Join-Path $build 'app.so') -Algorithm SHA256).Hash
    Assert-FileSha256 (Join-Path $Bundle 'data\app.so') $aotHash

    $sdkBin = Split-Path -Parent (Get-Command flutter.bat -CommandType Application | Select-Object -First 1).Source
    $tools = Join-Path $sdkBin 'cache\artifacts\engine\windows-x64'
    $finder = Join-Path $tools 'const_finder.dart.snapshot'
    $uri = 'package:flutter/src/widgets/icon_data.dart'
    $json = & (Join-Path $sdkBin 'cache\dart-sdk\bin\dart.exe') $finder `
        --kernel-file (Join-Path $build 'app.dill') --class-library-uri $uri --class-name IconData `
        --annotation-class-name _StaticIconProvider --annotation-class-library-uri $uri
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read icon constants' }
    $icons = ($json -join "`n") | ConvertFrom-Json
    if ($null -eq $icons.constantInstances -or $null -eq $icons.nonConstantLocations -or
        $icons.nonConstantLocations.Count -gt 0) {
        throw 'Cannot safely subset dynamic or unknown IconData'
    }
    $assets = Join-Path $Bundle 'data\flutter_assets'
    $manifest = Get-Content -LiteralPath (Join-Path $assets 'FontManifest.json') -Raw | ConvertFrom-Json
    # Windows PowerShell on CI can prefix the first codepoint with a UTF-8 BOM.
    # Only decimal digits and spaces go to font-subset. Keep this local to the function.
    $OutputEncoding = [System.Text.Encoding]::ASCII
    foreach ($entry in $manifest) {
        $family = $entry.family
        if ($family -notmatch '^(MaterialIcons|packages/material_symbols_icons/MaterialSymbols(Outlined|Rounded|Sharp))$') { continue }
        $codes = @($icons.constantInstances | Where-Object {
            $name = $_.fontFamily
            if ($_.fontPackage) { $name = "packages/$($_.fontPackage)/$name" }
            $name -ceq $family
        } | ForEach-Object { [int]$_.codePoint } | Sort-Object -Unique)
        if (!$codes.Count -or $entry.fonts.Count -ne 1) { continue }
        $font = Join-Path $assets $entry.fonts[0].asset
        $before = (Get-Item -LiteralPath $font).Length
        ($codes -join ' ') | & (Join-Path $tools 'font-subset.exe') "$font.subset" $font
        if ($LASTEXITCODE -ne 0) { throw "Font subsetting failed: $family" }
        $after = (Get-Item -LiteralPath "$font.subset").Length
        if ($after -le 0) { throw "Empty font subset: $family" }
        Move-Item -LiteralPath "$font.subset" -Destination $font -Force
        Write-Output "$family ($($codes.Count) icons): $before -> $after bytes"
    }
}

function Copy-DesktopLyricBundle {
    param(
        [Parameter(Mandatory)][string] $Source,
        [Parameter(Mandatory)][string] $Root
    )

    # Fail closed on SDK drift. Only the engine and ICU are interchangeable.
    foreach ($file in 'flutter_windows.dll', 'data\icudtl.dat') {
        $expected = (Get-FileHash -LiteralPath (Join-Path $Root $file) -Algorithm SHA256).Hash
        Assert-FileSha256 (Join-Path $Source $file) $expected
    }
    $target = Join-Path $Root 'desktop_lyric\data'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    foreach ($name in 'app.so', 'flutter_assets') {
        Copy-Item -LiteralPath (Join-Path $Source "data\$name") -Destination $target -Recurse
    }
    foreach ($file in Get-ChildItem -LiteralPath $Source -File) {
        if ($file.Name -eq 'flutter_windows.dll') { continue }
        if ($file.Name -eq 'native_assets.json') {
            # Both runners now see the same native asset map. Reject incompatible maps.
            Assert-FileSha256 (Join-Path $Root $file.Name) (Get-FileHash $file.FullName).Hash
            continue
        }
        if (Test-Path -LiteralPath (Join-Path $Root $file.Name)) {
            throw "Desktop lyric would overwrite player dependency: $($file.Name)"
        }
        Copy-Item -LiteralPath $file.FullName -Destination $Root
    }
}

function Assert-ReleaseLayout {
    param([Parameter(Mandatory)][string] $Root)

    $requiredDirectories = @(
        'data',
        'desktop_lyric\data'
    )
    $requiredFiles = @(
        'coriander_player.exe',
        'coriander_update_handoff.exe',
        'flutter_windows.dll',
        'BASS\bass.dll',
        'BASS\bassape.dll',
        'BASS\bassdsd.dll',
        'BASS\bassflac.dll',
        'BASS\bassmidi.dll',
        'BASS\bassopus.dll',
        'BASS\basswasapi.dll',
        'BASS\basswv.dll',
        'data\app.so',
        'data\icudtl.dat',
        'data\flutter_assets\FontManifest.json',
        'desktop_lyric.exe',
        'lyric_screen_retriever_plugin.dll',
        'lyric_window_manager_plugin.dll',
        'desktop_lyric\data\app.so',
        'desktop_lyric\data\flutter_assets\FontManifest.json'
    )

    foreach ($duplicate in 'desktop_lyric\flutter_windows.dll', 'desktop_lyric\data\icudtl.dat') {
        if (Test-Path -LiteralPath (Join-Path $Root $duplicate)) {
            throw "Unexpected duplicate runtime: $duplicate"
        }
    }
    $missing = [Collections.Generic.List[string]]::new()
    foreach ($relativePath in $requiredDirectories) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $relativePath) -PathType Container)) {
            $missing.Add($relativePath)
        }
    }
    foreach ($relativePath in $requiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $relativePath) -PathType Leaf)) {
            $missing.Add($relativePath)
        }
    }
    if ($missing.Count -gt 0) {
        throw "Release layout is incomplete. Missing: $($missing -join ', ')"
    }
}
