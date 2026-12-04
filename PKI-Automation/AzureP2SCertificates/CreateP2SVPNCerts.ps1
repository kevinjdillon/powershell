#requires -Version 5.1

<#
.SYNOPSIS
    Creates certificates for Azure VPN Gateway Point-to-Site (P2S)
    certificate authentication.

.DESCRIPTION
    Creates:
      - One self-signed P2S root CA certificate
      - One client certificate per client name
      - Base64-encoded root .CER for uploading to Azure
      - Password-protected client .PFX files
      - Optional backup .PFX of the root CA

    Certificates are created in:
      Cert:\CurrentUser\My
#>

# ============================================================
# Configuration
# ============================================================

$RootCertName = "AzureP2SRootCert"

# Give each endpoint its own certificate
$ClientNames = @(
    "P2S-Kevin-Laptop",
    "P2S-MandD-Laptop",
    "P2S-AltAdmin-Laptop"
)

# Certificate lifetimes
$RootCertYears   = 20
$ClientCertYears = 10

# Output directory
$OutputDirectory = Join-Path $PWD "AzureP2SCertificates"


# ============================================================
# Prepare output directory
# ============================================================

if (-not (Test-Path $OutputDirectory)) {
    New-Item `
        -Path $OutputDirectory `
        -ItemType Directory `
        -Force | Out-Null
}

Write-Host ""
Write-Host "Azure P2S Certificate Generator" -ForegroundColor Cyan
Write-Host "================================" -ForegroundColor Cyan
Write-Host "Output: $OutputDirectory"
Write-Host ""


# ============================================================
# Check for existing root certificate
# ============================================================

$ExistingRoot = Get-ChildItem "Cert:\CurrentUser\My" |
    Where-Object {
        $_.Subject -eq "CN=$RootCertName" -and
        $_.HasPrivateKey
    }

if ($ExistingRoot) {

    Write-Error @"
A certificate named '$RootCertName' already exists in:

    Cert:\CurrentUser\My

Thumbprint:
    $($ExistingRoot[0].Thumbprint)

The script is stopping to avoid accidentally replacing your
existing VPN root CA.
"@

    exit 1
}


# ============================================================
# Create root CA
# ============================================================

Write-Host "Creating root CA: $RootCertName" -ForegroundColor Yellow

$RootParams = @{
    Type              = "Custom"
    Subject           = "CN=$RootCertName"
    KeySpec           = "Signature"
    KeyExportPolicy   = "Exportable"
    KeyUsage          = "CertSign"
    KeyUsageProperty  = "Sign"
    KeyLength         = 2048
    HashAlgorithm     = "sha256"
    NotAfter          = (Get-Date).AddYears($RootCertYears)
    CertStoreLocation = "Cert:\CurrentUser\My"
}

$RootCert = New-SelfSignedCertificate @RootParams

if (-not $RootCert) {
    throw "Root certificate creation failed."
}

Write-Host "Root certificate created." -ForegroundColor Green
Write-Host "Thumbprint: $($RootCert.Thumbprint)"
Write-Host ""


# ============================================================
# Export Azure root public certificate (.CER)
# ============================================================

$RootCerPath = Join-Path $OutputDirectory "$RootCertName.cer"

Write-Host "Exporting Azure root public certificate..." -ForegroundColor Yellow

$RootCerBytes = $RootCert.Export(
    [System.Security.Cryptography.X509Certificates.X509ContentType]::Cert
)

$RootCerBase64 = [Convert]::ToBase64String(
    $RootCerBytes,
    [Base64FormattingOptions]::InsertLineBreaks
)

$RootCerContent = @"
-----BEGIN CERTIFICATE-----
$RootCerBase64
-----END CERTIFICATE-----
"@

Set-Content `
    -Path $RootCerPath `
    -Value $RootCerContent `
    -Encoding ASCII

Write-Host "Created: $RootCerPath" -ForegroundColor Green
Write-Host ""


# ============================================================
# Request PFX passwords
# ============================================================

Write-Host "Enter a password to protect the client PFX file." -ForegroundColor Yellow
$ClientPfxPassword = Read-Host `
    "Client PFX password" `
    -AsSecureString

Write-Host ""
Write-Host "Enter a DIFFERENT password for the ROOT CA backup." -ForegroundColor Yellow
$RootPfxPassword = Read-Host `
    "Root CA backup password" `
    -AsSecureString

Write-Host ""


# ============================================================
# Export root CA backup including private key
# ============================================================

$RootPfxPath = Join-Path $OutputDirectory "$RootCertName-BACKUP.pfx"

Write-Host "Exporting protected root CA backup..." -ForegroundColor Yellow

Export-PfxCertificate `
    -Cert $RootCert `
    -FilePath $RootPfxPath `
    -Password $RootPfxPassword `
    -ChainOption BuildChain |
    Out-Null

Write-Host "Created: $RootPfxPath" -ForegroundColor Green
Write-Host ""


# ============================================================
# Generate individual client certificates
# ============================================================

$GeneratedClients = @()

foreach ($ClientName in $ClientNames) {

    Write-Host "Creating client certificate: $ClientName" -ForegroundColor Yellow

    $ClientParams = @{
        Type              = "Custom"
        Subject           = "CN=$ClientName"
        DnsName           = $ClientName
        KeySpec           = "Signature"
        KeyExportPolicy   = "Exportable"
        KeyLength         = 2048
        HashAlgorithm     = "sha256"
        NotAfter          = (Get-Date).AddYears($ClientCertYears)
        CertStoreLocation = "Cert:\CurrentUser\My"
        Signer            = $RootCert

        # Client Authentication EKU
        TextExtension = @(
            "2.5.29.37={text}1.3.6.1.5.5.7.3.2"
        )
    }

    $ClientCert = New-SelfSignedCertificate @ClientParams

    if (-not $ClientCert) {
        throw "Failed creating certificate for $ClientName"
    }


    # --------------------------------------------------------
    # Export client PFX
    # --------------------------------------------------------

    $ClientPfxPath = Join-Path `
        $OutputDirectory `
        "$ClientName.pfx"

    Export-PfxCertificate `
        -Cert $ClientCert `
        -FilePath $ClientPfxPath `
        -Password $ClientPfxPassword `
        -ChainOption BuildChain |
        Out-Null


    # --------------------------------------------------------
    # Record result
    # --------------------------------------------------------

    $GeneratedClients += [PSCustomObject]@{
        Client       = $ClientName
        Subject      = $ClientCert.Subject
        Thumbprint   = $ClientCert.Thumbprint
        Expires      = $ClientCert.NotAfter
        PfxFile      = $ClientPfxPath
    }

    Write-Host "Created: $ClientPfxPath" -ForegroundColor Green
    Write-Host ""
}


# ============================================================
# Display results
# ============================================================

Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host " Azure P2S certificates successfully created " -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "ROOT CA" -ForegroundColor Yellow
Write-Host "Subject:    $($RootCert.Subject)"
Write-Host "Thumbprint: $($RootCert.Thumbprint)"
Write-Host "Expiration: $($RootCert.NotAfter)"
Write-Host ""

Write-Host "Azure upload certificate:" -ForegroundColor Yellow
Write-Host "  $RootCerPath"
Write-Host ""

Write-Host "Root CA PRIVATE KEY backup:" -ForegroundColor Red
Write-Host "  $RootPfxPath"
Write-Host ""

Write-Host "IMPORTANT:" -ForegroundColor Red
Write-Host "  Protect the root CA PFX carefully."
Write-Host "  Do NOT distribute the root CA private key to VPN clients."
Write-Host ""

Write-Host "CLIENT CERTIFICATES" -ForegroundColor Yellow

$GeneratedClients |
    Format-Table Client, Thumbprint, Expires, PfxFile -AutoSize

Write-Host ""
Write-Host "Next steps:" -ForegroundColor Cyan
Write-Host ""
Write-Host "1. Upload $RootCertName.cer to the Azure P2S VPN configuration."
Write-Host "2. Copy the appropriate client PFX to each Windows PC."
Write-Host "3. Import the PFX into the Current User certificate store."
Write-Host "4. Configure the Windows native SSTP VPN profile."
Write-Host ""