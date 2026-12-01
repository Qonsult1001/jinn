# ==============================================================================
#  jinn installer for Windows
#  https://github.com/Qonsult1001/jinn
# ==============================================================================
#
#  Run it:
#
#      irm https://github.com/Qonsult1001/jinn/releases/latest/download/install.ps1 | iex
#
#  What it does, in order:
#
#      1. Works out which build this computer needs (Intel/AMD or ARM, 64-bit).
#      2. Downloads that build and the release's checksum list from GitHub.
#      3. Checks the download against the checksum. A missing or wrong
#         checksum stops the install; nothing is changed on the computer.
#      4. Installs jinn.exe, replacing an older copy even while it is running.
#      5. Adds the install folder to your PATH (your user only, no admin rights).
#      6. Runs the new jinn once to prove it works.
#
#  Optional settings (set before running, e.g.  $env:JINN_VERSION = 'v1.2.3'):
#
#      JINN_VERSION       Install this exact version. Default: the version this
#                         script was published with, or the latest release.
#      JINN_INSTALL_DIR   Install into this folder.
#                         Default: %LOCALAPPDATA%\Programs\jinn
#      JINN_NO_PATH       Set to 1 to leave your PATH alone.
#
#  Works in Windows PowerShell 5.1 and PowerShell 7. Needs no admin rights.
#  Safe to run again: if the same build is already installed it says so and
#  changes nothing.
# ==============================================================================

function Install-Jinn {
    [CmdletBinding()]
    param()

    # Stop at the first failure instead of carrying on half-installed, and keep
    # the progress bar off: it makes downloads many times slower in 5.1.
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $repo = 'https://github.com/Qonsult1001/jinn'
    $publishedVersion = 'v0.1.1-factory'   # filled in when a release is published

    # ---- small helpers -------------------------------------------------------

    function Write-Step([string]$text) { Write-Host "  > $text" }
    function Write-Good([string]$text) { Write-Host "  ok $text" -ForegroundColor Green }
    function Write-Note([string]$text) { Write-Host "     $text" -ForegroundColor DarkGray }

    # Download with three attempts. Company proxies and Wi-Fi drop connections
    # often enough that one retry saves most failed installs.
    function Get-File([string]$url, [string]$outFile) {
        $attempt = 0
        while ($true) {
            $attempt++
            try {
                Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $outFile
                return
            } catch {
                if ($attempt -ge 3) {
                    throw "Could not download $url after $attempt attempts. $($_.Exception.Message)"
                }
                Start-Sleep -Seconds (2 * $attempt)
            }
        }
    }

    # The version a jinn.exe reports, or $null if it cannot be run.
    function Get-JinnVersion([string]$exe) {
        try {
            $first = (& $exe --version 2>$null | Select-Object -First 1)
            if ($first -match '(v?\d+\.\d+\.\d+[^\s]*)') { return $Matches[1] }
        } catch { }
        return $null
    }

    # ---- 1. what does this computer need? ------------------------------------

    # A 32-bit PowerShell on 64-bit Windows reports x86 for itself; the real
    # processor is in PROCESSOR_ARCHITEW6432.
    $cpu = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $cpu = $env:PROCESSOR_ARCHITEW6432 }
    if ($cpu -eq 'AMD64') { $arch = 'amd64' }
    elseif ($cpu -eq 'ARM64') { $arch = 'arm64' }
    else { throw "jinn needs 64-bit Windows (Intel/AMD or ARM). This computer reports: $cpu" }

    # Which release to take the files from.
    $version = $env:JINN_VERSION
    if (-not $version) { $version = $publishedVersion }
    if (-not $version -or $version -like '*VERSION*') { $version = 'latest' }
    if ($version -eq 'latest') { $from = "$repo/releases/latest/download" }
    else { $from = "$repo/releases/download/$version" }

    $asset = "jinn-windows-$arch.exe"
    $installDir = $env:JINN_INSTALL_DIR
    if (-not $installDir) { $installDir = Join-Path $env:LOCALAPPDATA 'Programs\jinn' }
    $target = Join-Path $installDir 'jinn.exe'

    Write-Host ''
    Write-Host "Installing jinn ($version, windows/$arch)"
    Write-Note "from $repo"
    Write-Note "into $installDir"
    Write-Host ''

    # Older Windows builds default to TLS 1.0/1.1, which GitHub refuses.
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }

    # Everything is downloaded into a private temporary folder and only moved
    # into place after it has passed the checksum.
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('jinn-install-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    try {
        # ---- 2. download -----------------------------------------------------

        $tmpExe = Join-Path $tmp 'jinn.exe'
        $tmpSums = Join-Path $tmp 'checksums.txt'
        Write-Step "Downloading $asset"
        Get-File "$from/$asset" $tmpExe
        Get-File "$from/checksums.txt" $tmpSums

        # ---- 3. verify -------------------------------------------------------

        # checksums.txt has one line per file:  <sha256>  <file name>
        $expected = $null
        foreach ($line in (Get-Content -Path $tmpSums)) {
            $parts = @(($line.Trim()) -split '\s+')
            if ($parts.Count -ge 2 -and $parts[1] -eq $asset) { $expected = $parts[0].ToLowerInvariant(); break }
        }
        if (-not $expected) {
            throw "The release has no checksum for $asset, so the download cannot be trusted. Nothing was installed."
        }
        $actual = (Get-FileHash -Path $tmpExe -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) {
            throw "The download does not match its checksum (expected $expected, got $actual). Nothing was installed. Try again; if it keeps failing, your network may be altering downloads."
        }
        Write-Good 'Checksum verified'

        # ---- 4. install ------------------------------------------------------

        $before = $null
        if (Test-Path -LiteralPath $target) {
            # Same file already installed? Then there is nothing to do.
            $installed = (Get-FileHash -Path $target -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($installed -eq $expected) {
                Write-Good "This build is already installed ($(Get-JinnVersion $target))"
                $alreadyCurrent = $true
            } else {
                $before = Get-JinnVersion $target
            }
        }

        if (-not $alreadyCurrent) {
            New-Item -ItemType Directory -Force -Path $installDir | Out-Null
            if (Test-Path -LiteralPath $target) {
                # Windows will not overwrite a program that is running (the jinn
                # daemon, for example), but it does allow renaming it. The old
                # copy keeps running until it stops; the next start uses the new one.
                $old = "$target.old"
                Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
                Move-Item -LiteralPath $target -Destination $old -Force
            }
            Move-Item -LiteralPath $tmpExe -Destination $target -Force
            # Clear the "downloaded from the internet" mark so Windows does not
            # ask for confirmation every time jinn starts.
            Unblock-File -LiteralPath $target -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath "$target.old" -Force -ErrorAction SilentlyContinue

            $after = Get-JinnVersion $target
            if (-not $after) {
                throw "jinn was copied to $target but would not start. Security software may be blocking it."
            }
            if ($before) { Write-Good "Updated jinn $before -> $after" } else { Write-Good "Installed jinn $after" }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ---- 5. PATH -------------------------------------------------------------

    # Compare folder by folder; a plain text search would also match a longer
    # path that merely starts with ours.
    function Test-OnPath([string]$pathList, [string]$dir) {
        foreach ($entry in ($pathList -split ';')) {
            if ($entry.Trim().TrimEnd('\') -ieq $dir.TrimEnd('\')) { return $true }
        }
        return $false
    }

    if ($env:JINN_NO_PATH -ne '1') {
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        if (-not $userPath) { $userPath = '' }
        if (-not (Test-OnPath $userPath $installDir)) {
            if ($userPath -and -not $userPath.EndsWith(';')) { $userPath += ';' }
            [Environment]::SetEnvironmentVariable('Path', $userPath + $installDir, 'User')
            Write-Good 'Added jinn to your PATH (new terminal windows will find it)'
        }
        # Make it usable in this window too, without reopening the terminal.
        if (-not (Test-OnPath $env:Path $installDir)) {
            $env:Path = $env:Path.TrimEnd(';') + ';' + $installDir
        }
    }

    # ---- 6. what next --------------------------------------------------------

    Write-Host ''
    Write-Host 'Next: connect this computer to your Design Factory server.'
    Write-Host '  jinn setup self-host --server-url <your server address> --app-url <your server address>'
    Write-Note 'Design Factory shows this command with your addresses filled in:'
    Write-Note 'open Runtimes, then "Add a machine".'
    Write-Host ''
}

# Run inside try/catch and never call "exit": this script is piped into the
# person's own PowerShell window, and "exit" would close it.
try {
    Install-Jinn
} catch {
    Write-Host ''
    Write-Host "jinn was not installed: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
}
