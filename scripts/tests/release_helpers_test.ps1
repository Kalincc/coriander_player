$ErrorActionPreference = 'Stop'

$scriptsDirectory = Split-Path -Parent $PSScriptRoot
. (Join-Path $scriptsDirectory 'release_helpers.ps1')

function Assert-Equal {
    param(
        [Parameter(Mandatory)] $Actual,
        [Parameter(Mandatory)] $Expected
    )
    if ($Actual -ne $Expected) {
        throw "Expected '$Expected', got '$Actual'."
    }
}

function Assert-Throws {
    param([Parameter(Mandatory)][scriptblock] $Action)
    try {
        & $Action
    }
    catch {
        return
    }
    throw 'Expected the action to throw.'
}

$fixtureRoot = Join-Path ([IO.Path]::GetTempPath()) (
    'coriander-release-helper-' + [guid]::NewGuid().ToString('N')
)

try {
    New-Item -ItemType Directory -Path $fixtureRoot | Out-Null
    Assert-Equal (ConvertFrom-ForkReleaseTag 'v1.5.1-kalin.1') '1.5.1-kalin.1'
    Assert-Throws { ConvertFrom-ForkReleaseTag 'v1.5.1' }

    $hashFixture = Join-Path $fixtureRoot 'hash.txt'
    Set-Content -LiteralPath $hashFixture -Value 'hash fixture' -NoNewline
    Assert-Throws { Assert-FileSha256 $hashFixture ('0' * 64) }

    $emptyRoot = Join-Path $fixtureRoot 'empty'
    New-Item -ItemType Directory -Path $emptyRoot | Out-Null
    Assert-Throws { Assert-ReleaseLayout $emptyRoot }

    Invoke-ProcessAndWait -FilePath $env:ComSpec -ArgumentList @('/d', '/c', 'exit 0')
    Assert-Throws {
        Invoke-ProcessAndWait -FilePath $env:ComSpec -ArgumentList @('/d', '/c', 'exit 7')
    }

    $completeRoot = Join-Path $fixtureRoot 'complete'
    $requiredFiles = @(
        'coriander_player.exe',
        'coriander_fm.exe',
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
    New-Item -ItemType Directory -Path (Join-Path $completeRoot 'data') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $completeRoot 'desktop_lyric\data') -Force | Out-Null
    foreach ($relativePath in $requiredFiles) {
        $filePath = Join-Path $completeRoot $relativePath
        New-Item -ItemType Directory -Path (Split-Path -Parent $filePath) -Force | Out-Null
        Set-Content -LiteralPath $filePath -Value '' -NoNewline
    }
    Assert-ReleaseLayout $completeRoot

    $source = Join-Path $fixtureRoot 'lyric'
    New-Item -ItemType Directory -Path "$source\data\flutter_assets" -Force | Out-Null
    Set-Content "$source\flutter_windows.dll" 'other engine'
    Assert-Throws { Copy-DesktopLyricBundle $source $completeRoot }
    Copy-Item "$completeRoot\flutter_windows.dll" $source -Force
    Set-Content "$source\data\icudtl.dat" 'other ICU'
    Assert-Throws { Copy-DesktopLyricBundle $source $completeRoot }
    Copy-Item "$completeRoot\data\icudtl.dat" "$source\data" -Force
    Set-Content "$source\data\app.so" 'lyrics'
    Set-Content "$source\data\flutter_assets\FontManifest.json" '[]'
    $stage = Join-Path $fixtureRoot 'stage'
    New-Item -ItemType Directory -Path "$stage\data" -Force | Out-Null
    Copy-Item "$source\flutter_windows.dll" $stage
    Copy-Item "$source\data\icudtl.dat" "$stage\data"
    Set-Content "$source\desktop_lyric.exe" 'runner'
    Copy-DesktopLyricBundle $source $stage
    Assert-Equal (Get-Content "$stage\desktop_lyric\data\app.so") 'lyrics'
    Assert-Equal (Get-Content "$stage\desktop_lyric.exe") 'runner'
    Copy-Item "$source\flutter_windows.dll" "$completeRoot\desktop_lyric"
    Assert-Throws { Assert-ReleaseLayout $completeRoot }

    Write-Output 'release_helpers_test: PASS'
}
finally {
    if (Test-Path -LiteralPath $fixtureRoot) {
        Remove-Item -LiteralPath $fixtureRoot -Recurse -Force
    }
}
