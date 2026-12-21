# Sign an authenticated portable build and the matching per-user NSIS installer.
[CmdletBinding(DefaultParameterSetName = 'Release')]
param(
    [Parameter(Mandatory)][string]$Zip,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$Sha256,
    [Parameter(Mandatory, ParameterSetName='Release')][ValidatePattern('^[a-fA-F0-9]{40}$')][string]$Thumbprint,
    [Parameter(Mandatory, ParameterSetName='Check')][switch]$Check
)
$ErrorActionPreference = 'Stop'
if ((Get-FileHash -LiteralPath $Zip).Hash -ne $Sha256) { throw 'Unexpected portable ZIP digest' }
if ((Split-Path $Zip -Leaf) -notmatch '^LightDesk-(\d+\.\d+\.\d+)-Windows-x64\.zip$') { throw 'Invalid version' }
$version = $Matches[1]
$tools = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1
if (!$tools) { throw 'Install the Windows SDK Signing Tools' }
$env:PATH = "$($tools.DirectoryName);$env:PATH"
$nsis = "${env:ProgramFiles(x86)}\NSIS\makensis.exe"
$timestamp = @('/tr', 'http://timestamp.digicert.com', '/td', 'SHA256')
$defines = @()
if ($Check) {
    if ($env:GITHUB_ACTIONS -ne 'true' -or $env:LIGHTDESK_TEST_RUNNER -ne 'github-hosted') {
        throw 'The ephemeral certificate check only runs in a disposable hosted job'
    }
    $testCert = New-SelfSignedCertificate -Subject 'CN=LightDesk CI test only' -Type CodeSigningCert `
        -CertStoreLocation Cert:\CurrentUser\My -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddHours(1)
    $Thumbprint = $testCert.Thumbprint
    $timestamp = @()
    $defines += '/DSIGN_TEST'
} else {
    $cert = Get-Item "Cert:\CurrentUser\My\$Thumbprint"
    if (!$cert.HasPrivateKey -or !$cert.Verify()) { throw 'No valid trusted signing identity' }
}
function Sign-Executable([string]$File) {
    & $tools.FullName sign /fd SHA256 /sha1 $Thumbprint @timestamp $File
    if ($LASTEXITCODE) { throw "Signing failed for $File" }
    if (!$Check) {
        & $tools.FullName verify /pa /tw $File
        if ($LASTEXITCODE) { throw "Signature or timestamp check failed for $File" }
    }
}

$work = Join-Path (Get-Location) ("lightdesk-" + [guid]::NewGuid())
try {
    Expand-Archive -LiteralPath $Zip -DestinationPath $work
    Copy-Item "$PSScriptRoot\windows.nsi" $work
    Push-Location $work
    try {
        Rename-Item LightDesk.exe LightDesk-Windows.exe
        Sign-Executable LightDesk-Windows.exe
        & $nsis "/DVERSION=$version" "/DSIGN_THUMBPRINT=$Thumbprint" "/DSIGN_TIMESTAMP=$($timestamp -join ' ')" @defines windows.nsi
        if ($LASTEXITCODE) { throw 'NSIS compilation or uninstaller signing failed' }
        Sign-Executable LightDesk-Setup.exe
        Rename-Item LightDesk-Windows.exe LightDesk.exe
        if ($Check) {
            $app = "$env:LOCALAPPDATA\Programs\LightDesk"
            if (Test-Path $app) { throw 'Expected an empty runner' }
            $install = Start-Process .\LightDesk-Setup.exe /S -Wait -PassThru
            if ($install.ExitCode) { throw 'Install failed' }
            foreach ($file in @('.\LightDesk-Setup.exe', "$app\LightDesk.exe", "$app\Uninstall.exe")) {
                if ((Get-AuthenticodeSignature $file).SignerCertificate.Thumbprint -ne $Thumbprint) {
                    throw "Unexpected signer for $file"
                }
            }
            $uninstall = Start-Process "$app\Uninstall.exe" /S -Wait -PassThru
            if ($uninstall.ExitCode -or (Test-Path $app)) { throw 'Uninstall failed' }
            Write-Host 'All three test signatures present. No release files retained.'
        } else {
            $base = "LightDesk-$version-Windows-x64"
            New-Item -ItemType Directory -Path release | Out-Null
            Compress-Archive -LiteralPath LightDesk.exe,LICENSE,NOTICE,dependencies.txt,mingw-w64.txt -DestinationPath "release\$base.zip"
            Move-Item LightDesk-Setup.exe "release\$base-Setup.exe"
            Get-FileHash release\* | Format-List
        }
    } finally { Pop-Location }
} finally {
    if ($Check) {
        Remove-Item $testCert.PSPath -DeleteKey
        if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    }
}
