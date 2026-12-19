param([Parameter(Mandatory)][string] $Path)
$ErrorActionPreference = 'Stop'
$sourceRoot = (Resolve-Path -LiteralPath $Path).Path

# Only patch the pinned desktop lyric checkout, never the Flutter SDK or pub cache.
function Set-LyricBuildFragment {
    param([string] $File, [string] $Before, [string] $After)
    $target = Join-Path $sourceRoot $File
    $source = [IO.File]::ReadAllText($target)
    if ([regex]::Matches($source, [regex]::Escape($Before)).Count -ne 1 -or $source.Contains($After)) {
        throw "Unexpected desktop lyric build input: $File"
    }
    [IO.File]::WriteAllText($target, $source.Replace($Before, $After))
}

# Both executables resolve Flutter and ICU relative to their own directory.
# The lyric app keeps a private AOT snapshot, asset manifest and plugin versions.
Set-LyricBuildFragment 'windows\runner\main.cpp' 'flutter::DartProject project(L"data");' @'
flutter::DartProject project(L"desktop_lyric/data/flutter_assets",
                               L"data/icudtl.dat",
                               L"desktop_lyric/data/app.so");
'@
Set-LyricBuildFragment 'windows\CMakeLists.txt' 'include(flutter/generated_plugins.cmake)' @'
include(flutter/generated_plugins.cmake)
foreach(plugin IN LISTS FLUTTER_PLUGIN_LIST)
  set_target_properties(${plugin}_plugin PROPERTIES OUTPUT_NAME "lyric_${plugin}_plugin")
endforeach()
'@
