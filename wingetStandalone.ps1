if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { 
    Write-host -ForegroundColor Red "[!] Cannot continue - No Admin privilege."; break 
}

function Invoke-wingetPS7Upgrade {

    Write-Host "[!] Found PowerShell 7"

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $ConfirmPreference = 'None'
    $ProgressPreference = 'SilentlyContinue'
    $NuGetMinimumVersion = [version]'2.8.5.201'
    $NuGetProvider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue |
    Where-Object {
        try {
            [version]$_.Version -ge $NuGetMinimumVersion
        }
        catch {
            $false
        }
    } |
    Select-Object -First 1

    if (-not $NuGetProvider) {
        Write-Host "[!] Installing NuGet"
        Install-PackageProvider `
            -Name NuGet `
            -MinimumVersion $NuGetMinimumVersion `
            -Scope AllUsers `
            -Force `
            -ForceBootstrap `
            -Confirm:$false `
            -ErrorAction Stop | Out-Null
    }
    if (-not (Get-PSRepository -Name PSGallery -ErrorAction SilentlyContinue)) {
        Write-Host "[!] PSGallery not registered - registering default repository"
        Register-PSRepository -Default -ErrorAction Stop
    }
    Write-Host "[!] Marking PSGallery as Trusted"
    Set-PSRepository -Name PSGallery -InstallationPolicy Trusted


    if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client)) {
        Write-Host "[!] Installing WinGet PowerShell module"
        Install-Module `
            -Name Microsoft.WinGet.Client `
            -Repository PSGallery `
            -Scope AllUsers `
            -Force `
            -AllowClobber `
            -Confirm:$false `
            -ErrorAction Stop
    }

    Import-Module Microsoft.WinGet.Client -Force -ErrorAction Stop

    $ExcludedPackages = @(
        "SampleAppHere"
    )
    Write-Host "[!] Initiating upgrade..."
    try {
        Get-WinGetPackage -ErrorAction Stop |
        Where-Object { $_.IsUpdateAvailable -and $_.Id -notin $ExcludedPackages } |
        ForEach-Object {
            Write-Host "Upgrading: $($_.Name) ($($_.Id))" -ForegroundColor Yellow
            $_ | Update-WinGetPackage -Force -IncludeUnknown -Mode Silent -ErrorAction Stop
        }
    }
    catch {
        Write-Host "[!] WinGet PowerShell module failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Invoke-wingetPS5Upgrade
    }
}

function Invoke-wingetPS5Upgrade {

    Write-Host "[!] Falling back to WinGet.exe"
    $wingetBinary = (Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $wingetBinary) {
        $wingetBinary = (Get-ChildItem "$env:ProgramFiles\WindowsApps" -Filter "winget.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1).Fullname
    }


    if ($null -eq $wingetBinary) {
        Write-Error "[!] winget.exe was not found. Aborting."
        return
    }
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8

    $ExcludedPackages = @(
        "SampleAppHere"
    )

    $upgradeOutput = & $wingetBinary upgrade --include-unknown

    $header = $upgradeOutput | Where-Object { $_ -match '^\s*Name\s+Id\s+Version' } |
    Select-Object -First 1

    if (-not $header) {
        throw "[!] Could not locate the Id column in winget output."
    }

    $idStart = $header.IndexOf('Id')
    $versionStart = $header.IndexOf('Version', $idStart)

    $packages = foreach ($line in $upgradeOutput) {
        if ($line.Length -le $versionStart -or
            $line -match '^\s*-{3,}' -or
            $line -eq $header) {
            continue
        }

        $id = $line.Substring($idStart, [Math]::Min(
                $versionStart - $idStart,
                $line.Length - $idStart
            )).Trim()

        if ($id -and $id -ne 'Id') {
            [PSCustomObject]@{ Id = $id }
        }
    }

    & $wingetBinary settings --enable BypassCertificatePinningForMicrosoftStore
    foreach ($package in $packages) {
        if ($ExcludedPackages -contains $package.Id) {
            Write-Host "Skipping excluded package: $($package.Id)"
            continue
        }
        Write-Host "Upgrading: $($package.Id)" -ForegroundColor Yellow
        & $wingetBinary upgrade $package.Id --accept-package-agreements --accept-source-agreements --include-unknown --nowarn --silent
    }
}

$pwsh = 'C:\Program Files\PowerShell\7\pwsh.exe'
if ($PSVersionTable.PSVersion.Major -eq 7) {
    Invoke-wingetPS7Upgrade
}
elseif (Test-Path $pwsh) {
    & $pwsh -NoProfile -File $PSCommandPath
}
else {
    Invoke-wingetPS5Upgrade
}
