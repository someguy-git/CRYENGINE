# Copyright 2026 Mazabodo. Custom addition to CRYENGINE 5.7.1, shared with the CRYENGINE community.
# Anyone interested is welcome to use and improve it.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$EngineRoot
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Windows Build Setup: Share the same dependency checks across all three batch entry points.
function Test-FbxSdk([string]$Directory) {
    $required = @('include/fbxsdk.h')
    foreach ($configuration in 'debug', 'release') {
        $required += "lib/vs2015/x64/$configuration/libfbxsdk-md.lib"
        $required += "lib/vs2015/x64/$configuration/libfbxsdk.dll"
    }
    foreach ($file in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $Directory $file) -PathType Leaf)) { return $false }
    }
    return $true
}

# Windows Build Setup: Download pinned optional SDK sources for the Sandbox LOD plugins.
function Install-PinnedFileSet([string]$SdkDirectory, [string]$Name, [string]$Upstream, [object[]]$Files) {
    $required = @($Files | Where-Object { $_.Required -eq $true } | ForEach-Object { $_.Path })
    $missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $SdkDirectory $_) -PathType Leaf) })
    if ($missing.Count -eq 0) { return }
    [Console]::Error.WriteLine("Downloading pinned $Name sources...")
    $staging = Join-Path $env:TEMP ("cry_sdk_${Name}_" + [guid]::NewGuid().ToString('N'))
    try {
        [void](New-Item -ItemType Directory -Force -Path $staging)
        foreach ($file in $Files) {
            $download = Join-Path $staging ([IO.Path]::GetFileName($file.Path))
            Invoke-WebRequest -UseBasicParsing -Uri $file.Url -OutFile $download | Out-Null
            $hash = (Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash
            if ($hash -ne $file.Sha256.ToUpperInvariant()) {
                throw "SHA256 mismatch for $($file.Path)."
            }
        }
        foreach ($file in $Files) {
            $source = Join-Path $staging ([IO.Path]::GetFileName($file.Path))
            $destination = Join-Path $SdkDirectory $file.Path
            $destinationDir = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $destinationDir -PathType Container)) {
                [void](New-Item -ItemType Directory -Force -Path $destinationDir)
            }
            Move-Item -LiteralPath $source -Destination $destination -Force
        }
        Set-Content -LiteralPath (Join-Path $SdkDirectory "$Name/UPSTREAM.txt") -Value $Upstream -Encoding ASCII
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    }
}

try {
    $root = (Resolve-Path -LiteralPath $EngineRoot).Path
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
        throw 'Install Visual Studio 2026 or Visual Studio 2026 Build Tools with Desktop development with C++.'
    }
    $instances = @(& $vswhere -version '[18.0,19.0)' -products '*' -property installationPath)
    if ($LASTEXITCODE -ne 0 -or $instances.Count -eq 0) {
        throw 'No complete Visual Studio 2026 installation was found. The bundled batch files use the VS 2026 generator.'
    }
    $cache = @('solutions_cmake/CMakeCache.txt', 'solutions_cmake/win64/CMakeCache.txt') |
        ForEach-Object { Join-Path $root $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
        Select-Object -First 1
    $sandbox = $true
    if ($cache) {
        $settings = Get-Content -LiteralPath $cache
        $sandbox = $settings -notcontains 'OPTION_SANDBOX:BOOL=OFF'
        $instanceSetting = $settings | Where-Object { $_ -match '^CMAKE_GENERATOR_INSTANCE:[^=]+=' } | Select-Object -First 1
        if ($instanceSetting) {
            $instance = ($instanceSetting -split '=', 2)[1].Replace('/', '\')
            if ($instance) {
                $instances = @($instances | Where-Object { $_ -eq $instance })
                if ($instances.Count -eq 0) { throw "The solution uses an unavailable Visual Studio instance: $instance. Regenerate it with VS 2026." }
            }
        }
    }
    $vsRoot = $null
    $selectedToolset = $null
    foreach ($instance in $instances) {
        if (-not (Test-Path -LiteralPath (Join-Path $instance 'MSBuild/Current/Bin/MSBuild.exe'))) { continue }
        $toolsets = Get-ChildItem -LiteralPath (Join-Path $instance 'VC/Tools/MSVC') -Directory -ErrorAction SilentlyContinue |
            Where-Object Name -Match '^14\.5\d\.\d+$' | Sort-Object { [version]$_.Name } -Descending
        foreach ($toolset in $toolsets) {
            if (-not (Test-Path -LiteralPath (Join-Path $toolset.FullName 'bin/Hostx64/x64/cl.exe'))) { continue }
            if ($sandbox -and -not (Test-Path -LiteralPath (Join-Path $toolset.FullName 'atlmfc/include/afxwin.h'))) { continue }
            $vsRoot = $instance
            $selectedToolset = $toolset.Name
            break
        }
        if ($vsRoot) { break }
    }
    if (-not $vsRoot) {
        throw 'In Visual Studio Installer, add MSVC v145 C++ x64/x86 build tools and MSBuild. Sandbox also requires C++ MFC for v145 (x86 & x64).'
    }
    $sdk = '10.0.26100.0'
    $kits = (Get-ItemProperty 'HKLM:/SOFTWARE/Microsoft/Windows Kits/Installed Roots' -Name KitsRoot10 -ErrorAction SilentlyContinue).KitsRoot10
    if (-not $kits -or -not (Test-Path -LiteralPath (Join-Path $kits "Include/$sdk/um/Windows.h")) -or
        -not (Test-Path -LiteralPath (Join-Path $kits "Lib/$sdk/um/x64/kernel32.lib")) -or
        -not (Test-Path -LiteralPath (Join-Path $kits "Lib/$sdk/ucrt/x64/ucrt.lib"))) {
        throw "Install Windows SDK $sdk from Visual Studio Installer. The engine toolchain uses that version."
    }

    $cmake = Join-Path $root 'Tools/CMake/Win32/bin/cmake.exe'
    if (-not (Test-Path -LiteralPath $cmake -PathType Leaf)) { throw "Bundled CMake is missing: $cmake" }
    $sdkDirectory = Join-Path $root 'Code/SDKs'
    & $cmake "-DCRYENGINE_DIR=$root" "-DSDK_DIR=$sdkDirectory" -DOPTION_ENGINE=ON -P (Join-Path $root 'Tools/CMake/DownloadSDKs.cmake') |
        ForEach-Object { [Console]::Error.WriteLine($_) }
    if ($LASTEXITCODE -ne 0) { throw 'Crytek SDK setup failed. See the CMake error above.' }

    if ($sandbox) {
        $fbx = Join-Path $sdkDirectory 'FbxSdk'
        if (-not (Test-FbxSdk $fbx)) {
            $installed = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } |
                ForEach-Object { Join-Path $_ 'Autodesk/FBX/FBX SDK/2016.1' } |
                Where-Object { Test-FbxSdk $_ } | Select-Object -First 1
            if ($installed) {
                [void](New-Item -ItemType Directory -Force -Path $fbx)
                Copy-Item -Path (Join-Path $installed '*') -Destination $fbx -Recurse -Force
            } else {
                $url = 'https://images.autodesk.com/adsk/files/fbx20161_fbxsdk_vs2015_win0.exe'
                $installer = Join-Path $env:TEMP 'fbx20161_fbxsdk_vs2015_win0.exe'
                if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) {
                    [Console]::Error.WriteLine('Downloading the Autodesk FBX SDK 2016.1 installer...')
                    $partial = "$installer.download"
                    try {
                        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $partial
                        Move-Item -LiteralPath $partial -Destination $installer -Force
                    } finally {
                        if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
                    }
                }
                throw "Run the Autodesk installer at $installer, accept the license, install to its default location, then rerun this batch file. Installer: $url"
            }
            if (-not (Test-FbxSdk $fbx)) { throw "The FBX SDK copy is incomplete: $fbx" }
        }
        $lodPackages = @(
            @{
                Name = 'meshoptimizer'
                Upstream = "meshoptimizer v1.3`nhttps://github.com/zeux/meshoptimizer/releases/tag/v1.3"
                Files = @(
                    @{ Path = 'meshoptimizer/meshoptimizer.h'; Url = 'https://raw.githubusercontent.com/zeux/meshoptimizer/v1.3/src/meshoptimizer.h'; Sha256 = 'e3688ef553f603391747895a5c221ef1528574cc7f8173782417a96cb531f61b'; Required = $true },
                    @{ Path = 'meshoptimizer/allocator.cpp'; Url = 'https://raw.githubusercontent.com/zeux/meshoptimizer/v1.3/src/allocator.cpp'; Sha256 = 'd2cc48691fe2f4c6d097bf7a766389cfb7f83ca14a5f747e3944332656d02254'; Required = $true },
                    @{ Path = 'meshoptimizer/simplifier.cpp'; Url = 'https://raw.githubusercontent.com/zeux/meshoptimizer/v1.3/src/simplifier.cpp'; Sha256 = '719303b6970398631e30724e8eebc6cd2e7e08b67fe8ab7cbf7eecafdaa08616'; Required = $true },
                    @{ Path = 'meshoptimizer/vfetchoptimizer.cpp'; Url = 'https://raw.githubusercontent.com/zeux/meshoptimizer/v1.3/src/vfetchoptimizer.cpp'; Sha256 = 'aa534bb8150ca27ae229c58a0dc51f85f9acccbc5d4214f4c82edd91fc08e478'; Required = $true },
                    @{ Path = 'meshoptimizer/LICENSE.md'; Url = 'https://raw.githubusercontent.com/zeux/meshoptimizer/v1.3/LICENSE.md'; Sha256 = 'f03037ca7bad1e3eb7f4a63fa6084a8baabd5ba30d3c239a9a7f35705d873e26' }
                )
            },
            @{
                Name = 'xatlas'
                Upstream = "xatlas f700c7790aaa030e794b52ba7791a05c085faf0c`nhttps://github.com/jpcy/xatlas/commit/f700c7790aaa030e794b52ba7791a05c085faf0c"
                Files = @(
                    @{ Path = 'xatlas/xatlas.h'; Url = 'https://raw.githubusercontent.com/jpcy/xatlas/f700c7790aaa030e794b52ba7791a05c085faf0c/source/xatlas/xatlas.h'; Sha256 = 'e7675335ad8ab1c1cc9060ad153cf6b8ba2ee914282044eb5f02c49590218fbd'; Required = $true },
                    @{ Path = 'xatlas/xatlas.cpp'; Url = 'https://raw.githubusercontent.com/jpcy/xatlas/f700c7790aaa030e794b52ba7791a05c085faf0c/source/xatlas/xatlas.cpp'; Sha256 = '0ed0283aad005c94738cb0cc4612dba264379d29dea5b3c9b242f2d4752d5df4'; Required = $true },
                    @{ Path = 'xatlas/LICENSE'; Url = 'https://raw.githubusercontent.com/jpcy/xatlas/f700c7790aaa030e794b52ba7791a05c085faf0c/LICENSE'; Sha256 = '2c16d5b1c2808277fe975b4f70f0fd9afc9b3bcf04e6c676665a82cb2d5579e3' }
                )
            }
        )
        foreach ($package in $lodPackages) {
            try {
                Install-PinnedFileSet $sdkDirectory $package.Name $package.Upstream $package.Files
            } catch {
                [Console]::Error.WriteLine("Optional: Could not install pinned $($package.Name) sources: $($_.Exception.Message)")
            }
        }
        $lodSdkComplete = $true
        foreach ($package in $lodPackages) {
            foreach ($file in $package.Files) {
                if ($file.Required -and -not (Test-Path -LiteralPath (Join-Path $sdkDirectory $file.Path) -PathType Leaf)) { $lodSdkComplete = $false }
            }
        }
        if (-not $lodSdkComplete) {
            [Console]::Error.WriteLine('Optional: LOD Generator and Bridge Export Tool are disabled. Add meshoptimizer and xatlas source files to Code/SDKs to enable them.')
        }
    }
    # Keep stdout reserved for the toolchain values read by the batch callers.
    Write-Output "$vsRoot|$selectedToolset"
} catch {
    [Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
    exit 2
}
