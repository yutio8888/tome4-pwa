param(
    [ValidateSet('windows-x64')]
    [string]$Target = 'windows-x64',
    [ValidateSet('debug', 'release')]
    [string]$Configuration = 'release',
    [switch]$SyncRuntime,
    [switch]$VerifyRuntime
)

$ErrorActionPreference = 'Stop'
$UpstreamCommit = '1edc3e52b67eaf6ce5f809be8e17d6862594b8bc'
$ArchiveTree = '64c574bf526be1270683a620e0a82d70620d8c48'
$RepoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$SourceDir = Join-Path $RepoRoot 'src/luajit2'
$Metadata = Join-Path $RepoRoot 'src/luajit2.UPSTREAM'
$Stage = Join-Path $RepoRoot "build/deps/luajit/$Target/$Configuration"
$RuntimeDir = Join-Path $RepoRoot 'game/thirdparty/jit'
$AllowedStageRoot = [System.IO.Path]::GetFullPath((Join-Path $RepoRoot 'build/deps/luajit'))

if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'windows-x64 must be built from an x64 MinGW-w64 environment'
}
if (-not (Test-Path -LiteralPath (Join-Path $SourceDir 'Makefile') -PathType Leaf)) {
    throw 'LuaJIT source tree is missing'
}
if (-not (Select-String -LiteralPath $Metadata -SimpleMatch "commit=$UpstreamCommit" -Quiet)) {
    throw 'LuaJIT upstream metadata does not match the pinned commit'
}
if (-not (Get-Command mingw32-make -ErrorAction SilentlyContinue)) {
    throw 'mingw32-make is required'
}
if (-not (Get-Command gcc -ErrorAction SilentlyContinue)) {
    throw 'an x86_64 MinGW-w64 gcc is required'
}
$CompilerTarget = (& gcc -dumpmachine).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or -not $CompilerTarget.StartsWith('x86_64-')) {
    throw "windows-x64 requires an x86_64 MinGW-w64 compiler (got $CompilerTarget)"
}
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    throw 'git is required to verify the vendored LuaJIT archive'
}

$WorkRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("te4-luajit-build-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $WorkRoot | Out-Null
try {
    $WorkSource = Join-Path $WorkRoot 'luajit'
    Copy-Item -LiteralPath $SourceDir -Destination $WorkSource -Recurse
    & git -C $WorkSource init -q
    & git -C $WorkSource add -f .
    $ActualTree = (& git -C $WorkSource write-tree).Trim()
    if ($LASTEXITCODE -ne 0 -or $ActualTree -ne $ArchiveTree) {
        throw "LuaJIT vendor tree differs from pinned archive: expected $ArchiveTree, got $ActualTree"
    }
    & mingw32-make -C $WorkSource clean 2>$null

    $MakeArgs = @('-C', $WorkSource, '-j2', 'BUILDMODE=static')
    if ($Configuration -eq 'debug') { $MakeArgs += 'XCFLAGS=-DLUA_USE_ASSERT' }
    & mingw32-make @MakeArgs
    if ($LASTEXITCODE -ne 0) { throw "LuaJIT build failed with exit code $LASTEXITCODE" }
    $BuiltLuaJit = Join-Path $WorkSource 'src/luajit.exe'
    & $BuiltLuaJit -E -e 'local ffi=require("ffi"); assert(jit.version:match("^LuaJIT 2%.1") and jit.status() and ffi.abi("gc64"))'
    if ($LASTEXITCODE -ne 0) { throw 'built LuaJIT does not provide JIT, FFI, and GC64 as required' }

    $NewStage = Join-Path $WorkRoot 'stage'
    New-Item -ItemType Directory -Path (Join-Path $NewStage 'include'), (Join-Path $NewStage 'lib'), (Join-Path $NewStage 'share/jit') | Out-Null
    foreach ($Header in @('lua.h', 'lauxlib.h', 'lualib.h', 'luaconf.h', 'luajit.h', 'lua.hpp')) {
        Copy-Item -LiteralPath (Join-Path $WorkSource "src/$Header") -Destination (Join-Path $NewStage "include/$Header")
    }
    Copy-Item -LiteralPath (Join-Path $WorkSource 'src/libluajit.a') -Destination (Join-Path $NewStage 'lib/libluajit.a')
    Get-ChildItem -LiteralPath (Join-Path $WorkSource 'src/jit') -Filter '*.lua' | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $NewStage 'share/jit')
    }
    @{
        upstream_commit = $UpstreamCommit
        archive_tree = $ArchiveTree
        target = $Target
        configuration = $Configuration
        build_mode = 'static'
        gc64 = $true
        lua52_compat = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $NewStage 'manifest.json') -Encoding utf8

    $ResolvedStage = [System.IO.Path]::GetFullPath($Stage)
    if (-not $ResolvedStage.StartsWith($AllowedStageRoot + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to replace unexpected stage path: $ResolvedStage"
    }
    if (Test-Path -LiteralPath $ResolvedStage) {
        $StageItem = Get-Item -LiteralPath $ResolvedStage -Force
        if (($StageItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to replace reparse-point stage: $ResolvedStage"
        }
        Remove-Item -LiteralPath $ResolvedStage -Recurse -Force
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $ResolvedStage) -Force | Out-Null
    Move-Item -LiteralPath $NewStage -Destination $ResolvedStage

    if ($SyncRuntime) {
        Get-ChildItem -LiteralPath $RuntimeDir -Filter '*.lua' -File | Remove-Item -Force
        Get-ChildItem -LiteralPath (Join-Path $ResolvedStage 'share/jit') -Filter '*.lua' -File | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $RuntimeDir
        }
    }
    if ($SyncRuntime -or $VerifyRuntime) {
        $StageFiles = Get-ChildItem -LiteralPath (Join-Path $ResolvedStage 'share/jit') -Filter '*.lua' -File | Sort-Object Name
        $RuntimeFiles = Get-ChildItem -LiteralPath $RuntimeDir -Filter '*.lua' -File | Sort-Object Name
        if (($StageFiles.Name -join "`n") -ne ($RuntimeFiles.Name -join "`n")) { throw 'Runtime JIT script list is out of sync' }
        foreach ($File in $StageFiles) {
            $RuntimeFile = Join-Path $RuntimeDir $File.Name
            if ((Get-FileHash -LiteralPath $File.FullName).Hash -ne (Get-FileHash -LiteralPath $RuntimeFile).Hash) {
                throw "Runtime JIT script differs: $($File.Name)"
            }
        }
    }

    Write-Host "LuaJIT $UpstreamCommit staged at $ResolvedStage"
}
finally {
    if (Test-Path -LiteralPath $WorkRoot) {
        $WorkItem = Get-Item -LiteralPath $WorkRoot -Force
        if (($WorkItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0 -and $WorkRoot.StartsWith([System.IO.Path]::GetTempPath())) {
            Remove-Item -LiteralPath $WorkRoot -Recurse -Force
        }
    }
}
