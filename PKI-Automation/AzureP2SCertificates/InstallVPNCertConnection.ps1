#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter()]
    [SecureString]$PfxPassword,

    [Parameter()]
    [switch]$Force,

    [Parameter()]
    [switch]$MachineCertAuth
)

$ErrorActionPreference = "Stop"

# ============================================================================
# Configuration
# ============================================================================

$VpnName = "vnet-techsupport"

$VpnServer = "azuregateway-b2410032-9860-46f8-94d4-77e51b7a9edf-87fc386b11ae.vpn.azure.com"

$VpnRoutes = @(
    "10.10.0.0/16",
    "172.20.100.0/24"
)

# ============================================================================
# Locate PFX certificate
# ============================================================================

$PfxFiles = @(
Get-ChildItem `
-Path $PSScriptRoot `
-Filter "*.pfx" `
-File |
Sort-Object Name
)

if ($PfxFiles.Count -eq 0) {
throw "No PFX certificate file was found in the script directory: $PSScriptRoot"
}

$PfxFile = $PfxFiles[0]
$PfxPath = $PfxFile.FullName

if ($PfxFiles.Count -gt 1) {
Write-Warning "Multiple PFX files were found. Using the first file alphabetically: $($PfxFile.Name)"
}

Write-Host "Using PFX certificate: $($PfxFile.Name)" -ForegroundColor Cyan

# ============================================================================
# Azure-generated EAP-TLS configuration
# ============================================================================

$EAP = @'
<EapHostConfig
    xmlns="http://www.microsoft.com/provisioning/EapHostConfig">
    <EapMethod>
        <Type xmlns="http://www.microsoft.com/provisioning/EapCommon">13</Type>
        <VendorId xmlns="http://www.microsoft.com/provisioning/EapCommon">0</VendorId>
        <VendorType xmlns="http://www.microsoft.com/provisioning/EapCommon">0</VendorType>
        <AuthorId xmlns="http://www.microsoft.com/provisioning/EapCommon">0</AuthorId>
    </EapMethod>
    <Config xmlns="http://www.microsoft.com/provisioning/EapHostConfig">
        <Eap xmlns="http://www.microsoft.com/provisioning/BaseEapConnectionPropertiesV1">
            <Type>13</Type>
            <EapType xmlns="http://www.microsoft.com/provisioning/EapTlsConnectionPropertiesV1">
                <CredentialsSource>
                    <CertificateStore>
                        <SimpleCertSelection>true</SimpleCertSelection>
                    </CertificateStore>
                </CredentialsSource>
                <ServerValidation>
                    <DisableUserPromptForServerValidation>false</DisableUserPromptForServerValidation>
                    <ServerNames></ServerNames>
                </ServerValidation>
                <DifferentUsername>false</DifferentUsername>
                <PerformServerValidation
                    xmlns="http://www.microsoft.com/provisioning/EapTlsConnectionPropertiesV2">false</PerformServerValidation>
                <AcceptServerName
                    xmlns="http://www.microsoft.com/provisioning/EapTlsConnectionPropertiesV2">false</AcceptServerName>
                <TLSExtensions
                    xmlns="http://www.microsoft.com/provisioning/EapTlsConnectionPropertiesV2">
                    <FilteringInfo
                        xmlns="http://www.microsoft.com/provisioning/EapTlsConnectionPropertiesV3">
                        <CAHashList Enabled="true">
                            <IssuerHash>92 C3 2C B4 94 BD 67 3C 42 79 62 22 07 22 66 1C CD 5C 7F 0F </IssuerHash>
                        </CAHashList>
                    </FilteringInfo>
                </TLSExtensions>
            </EapType>
        </Eap>
    </Config>
</EapHostConfig>
'@

# ============================================================================
# Banner
# ============================================================================

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host " Azure Point-to-Site VPN Installation" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "User:     $env:USERDOMAIN\$env:USERNAME"
Write-Host "Computer: $env:COMPUTERNAME"
Write-Host "VPN:      $VpnName"
Write-Host ""

# ============================================================================
# Validate environment
# ============================================================================

if (-not (Test-Path -LiteralPath $PfxPath)) {
    throw "PFX file not found: $PfxPath"
}

Write-Host "PFX file: $PfxPath" -ForegroundColor Gray

# ============================================================================
# Get PFX password
# ============================================================================

if (-not $PfxPassword) {
    $PfxPassword = Read-Host "Enter the PFX password" -AsSecureString
}

# ============================================================================
# Import client certificate and certificate chain
# ============================================================================

Write-Host ""
Write-Host "Installing VPN client certificate..." -ForegroundColor Yellow

try {

    $ImportedCertificates = Import-PfxCertificate `
        -FilePath $PfxPath `
        -CertStoreLocation "Cert:\CurrentUser\My" `
        -Password $PfxPassword

    if (-not $ImportedCertificates) {
        throw "Import-PfxCertificate did not return a certificate."
    }

    $ClientCertificate = $ImportedCertificates |
        Where-Object { $_.HasPrivateKey } |
        Select-Object -First 1

    if (-not $ClientCertificate) {
        throw "No certificate containing a private key was found after PFX import."
    }

    Write-Host "Client certificate installed successfully." -ForegroundColor Green

    Write-Host ""
    Write-Host "Client certificate:" -ForegroundColor Cyan

    $ClientCertificate |
        Select-Object Subject,
                      Issuer,
                      Thumbprint,
                      NotBefore,
                      NotAfter,
                      HasPrivateKey |
        Format-List
}
catch {
    Write-Error "Certificate installation failed: $($_.Exception.Message)"
    exit 1
}

# ============================================================================
# Validate certificate chain
# ============================================================================

Write-Host "Validating certificate chain..." -ForegroundColor Yellow

$Chain = New-Object System.Security.Cryptography.X509Certificates.X509Chain

if (-not $Chain.Build($ClientCertificate)) {

    Write-Warning "Windows could not build a trusted certificate chain."

    foreach ($Status in $Chain.ChainStatus) {
        Write-Warning "$($Status.Status): $($Status.StatusInformation)"
    }
}
else {

    Write-Host "Certificate chain validated successfully." -ForegroundColor Green

    Write-Host ""
    Write-Host "Certificate chain:" -ForegroundColor Cyan

    foreach ($Element in $Chain.ChainElements) {
        Write-Host "  $($Element.Certificate.Subject)"
    }
}

# ============================================================================
# Check existing VPN connection
# ============================================================================

Write-Host ""
Write-Host "Checking for existing VPN connection..." -ForegroundColor Yellow

$Connection = Get-VpnConnection -Name $VpnName -ErrorAction SilentlyContinue

if ($null -ne $Connection) {

    if (-not $Force) {

        $Title = "Confirm VPN update"

        $Question = @"
A VPN connection named '$VpnName' already exists.

Do you want to replace it?
"@

        $Choices = "&Yes", "&No"

        $Decision = $Host.UI.PromptForChoice(
            $Title,
            $Question,
            $Choices,
            1
        )

        if ($Decision -eq 1) {
            Write-Host "Existing VPN connection retained. Exiting."
            exit 0
        }
    }

    try {

        Remove-VpnConnection `
            -Name $VpnName `
            -Force `
            -ErrorAction Stop

        Write-Host "Removed existing VPN connection." -ForegroundColor Green
    }
    catch {
        Write-Error "Error removing existing VPN connection: $_"
        exit 1
    }
}

# ============================================================================
# Create VPN connection
# ============================================================================

Write-Host ""
Write-Host "Creating VPN connection '$VpnName'..." -ForegroundColor Yellow

try {

    if (-not $MachineCertAuth) {

        Add-VpnConnection `
            -Name $VpnName `
            -ServerAddress $VpnServer `
            -TunnelType Ikev2 `
            -AuthenticationMethod Eap `
            -SplitTunneling:$true `
            -RememberCredential `
            -EncryptionLevel Optional `
            -EapConfigXmlStream $EAP `
            -PassThru
    }
    else {

        Add-VpnConnection `
            -Name $VpnName `
            -ServerAddress $VpnServer `
            -TunnelType Ikev2 `
            -AuthenticationMethod MachineCertificate `
            -SplitTunneling:$true `
            -RememberCredential `
            -EncryptionLevel Optional `
            -PassThru
    }

    Write-Host "VPN connection created successfully." -ForegroundColor Green
}
catch {
    Write-Error "Error creating VPN connection: $_"
    exit 1
}

# ============================================================================
# Modify per-user RAS phonebook
# ============================================================================

$PbkPath = Join-Path `
    $env:APPDATA `
    "Microsoft\Network\Connections\Pbk\rasphone.pbk"

Write-Host ""
Write-Host "Updating Windows VPN phonebook..." -ForegroundColor Yellow

try {

    if (-not (Test-Path -LiteralPath $PbkPath)) {
        throw "RAS phonebook was not found: $PbkPath"
    }

    $PbkContent = Get-Content -LiteralPath $PbkPath -Raw

    $PbkContent = $PbkContent `
        -replace "DisableClassBasedDefaultRoute=0",
                 "DisableClassBasedDefaultRoute=1"

    $PbkContent = $PbkContent `
        -replace "PlumbIKEv2TSAsRoutes=0",
                 "PlumbIKEv2TSAsRoutes=1"

    $PbkContent = $PbkContent `
        -replace "AutoTiggerCapable=0",
                 "AutoTiggerCapable=1"

    Set-Content `
        -LiteralPath $PbkPath `
        -Value $PbkContent

    Write-Host "VPN phonebook updated successfully." -ForegroundColor Green
}
catch {
    Write-Warning "Error editing the PBK file: $_"
}

# ============================================================================
# Add VPN routes
# ============================================================================

Write-Host ""
Write-Host "Configuring VPN routes..." -ForegroundColor Yellow

foreach ($Route in $VpnRoutes) {

    try {

        Add-VpnConnectionRoute `
            -ConnectionName $VpnName `
            -DestinationPrefix $Route `
            -ErrorAction Stop

        Write-Host "  Added route: $Route" -ForegroundColor Green
    }
    catch {
        Write-Warning "Unable to add route $Route`: $_"
    }
}

# ============================================================================
# Final validation
# ============================================================================

Write-Host ""
Write-Host "Validating VPN configuration..." -ForegroundColor Yellow

$FinalConnection = Get-VpnConnection `
    -Name $VpnName `
    -ErrorAction SilentlyContinue

if (-not $FinalConnection) {
    Write-Error "VPN connection could not be found after installation."
    exit 1
}

Write-Host ""
Write-Host "========================================" -ForegroundColor Green
Write-Host " Installation Complete" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
Write-Host ""

$FinalConnection |
    Select-Object Name,
                  ServerAddress,
                  TunnelType,
                  AuthenticationMethod,
                  SplitTunneling,
                  ConnectionStatus |
    Format-List

Write-Host "Client certificate:" -ForegroundColor Cyan
Write-Host "  $($ClientCertificate.Subject)"
Write-Host "  Thumbprint: $($ClientCertificate.Thumbprint)"
Write-Host ""

Write-Host "VPN routes:" -ForegroundColor Cyan

foreach ($Route in $VpnRoutes) {
    Write-Host "  $Route"
}

Write-Host ""
Write-Host "The VPN connection should now appear under:" -ForegroundColor Cyan
Write-Host "Settings > Network & internet > VPN"
Write-Host ""