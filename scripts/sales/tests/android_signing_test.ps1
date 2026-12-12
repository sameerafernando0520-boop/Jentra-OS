#requires -Version 5.1
# Proves that a Sales release build stops before compiling when it names no
# identity, when production signing values are missing, or when they name the
# Android debug key. Uses empty placeholder files in a temporary directory: no
# keystore or key is created, and every case fails at Gradle configuration.
# With -DevelopmentApk, also checks that the development release is
# com.jentra.sales.dev, so a debug-signed APK never carries the production id.
param(
    [string]$DevelopmentApk,
    [string]$AndroidSdk = $(if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path "$env:LOCALAPPDATA" 'Android/Sdk' })
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
$app = Join-Path $repo 'apps/jentra_sales'
$signingVariables = @('JENTRA_SALES_KEYSTORE', 'JENTRA_SALES_KEY_ALIAS', 'JENTRA_SALES_SIGNING_PASSWORD')
$saved = @{}
foreach ($name in $signingVariables) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('jentra-sales-signing-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$upload = Join-Path $scratch 'upload.p12'
$debugStore = Join-Path $scratch 'debug.keystore'
foreach ($placeholder in @($upload, $debugStore)) { [IO.File]::WriteAllBytes($placeholder, [byte[]]@()) }
$passed = 0

function Invoke-ReleaseRefusal([string]$Name, [string[]]$ProjectArgs, [hashtable]$Signing, [string]$Expected) {
    foreach ($variable in $signingVariables) {
        $value = if ($Signing.ContainsKey($variable)) { $Signing[$variable] } else { $null }
        [Environment]::SetEnvironmentVariable($variable, $value)
    }
    $arguments = @('build', 'apk', '--release', '--no-pub', '--target-platform=android-arm64') +
        @($ProjectArgs | ForEach-Object { "--android-project-arg=$_" }) +
        @('--dart-define-from-file=config/development.json')
    Push-Location -LiteralPath $app
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = (& flutter @arguments 2>&1 | Out-String)
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousPreference
        Pop-Location
    }
    if ($exitCode -eq 0) { throw "SALES_SIGNING_CHECK_FAILED: $Name built a release APK." }
    if ($output -notmatch [regex]::Escape($Expected)) {
        Write-Host $output
        throw "SALES_SIGNING_CHECK_FAILED: $Name did not stop with: $Expected"
    }
    Write-Host "ok - $Name"
    $script:passed++
}

try {
    $production = 'jentraProductionSigning=true'
    Invoke-ReleaseRefusal 'release without an identity' @() @{} 'Sales release builds must name a signing identity'
    Invoke-ReleaseRefusal 'both identities' @('jentraDevelopmentRelease=true', $production) @{} 'Choose one Sales signing identity.'
    Invoke-ReleaseRefusal 'production without signing values' @($production) @{} 'Sales release signing is not configured: JENTRA_SALES_KEYSTORE'
    Invoke-ReleaseRefusal 'production without an alias' @($production) @{ JENTRA_SALES_KEYSTORE = $upload } 'Sales release signing is not configured: JENTRA_SALES_KEY_ALIAS'
    Invoke-ReleaseRefusal 'production without a password' @($production) @{ JENTRA_SALES_KEYSTORE = $upload; JENTRA_SALES_KEY_ALIAS = 'jentra-sales' } 'Sales release signing is not configured: JENTRA_SALES_SIGNING_PASSWORD'
    Invoke-ReleaseRefusal 'production with a missing keystore' @($production) @{ JENTRA_SALES_KEYSTORE = (Join-Path $scratch 'missing.p12'); JENTRA_SALES_KEY_ALIAS = 'jentra-sales'; JENTRA_SALES_SIGNING_PASSWORD = 'placeholder' } 'Sales release keystore is unavailable'
    Invoke-ReleaseRefusal 'production with the debug keystore' @($production) @{ JENTRA_SALES_KEYSTORE = $debugStore; JENTRA_SALES_KEY_ALIAS = 'jentra-sales'; JENTRA_SALES_SIGNING_PASSWORD = 'placeholder' } 'The Android debug key cannot sign the Sales production identity.'
    Invoke-ReleaseRefusal 'production with the debug alias' @($production) @{ JENTRA_SALES_KEYSTORE = $upload; JENTRA_SALES_KEY_ALIAS = 'androiddebugkey'; JENTRA_SALES_SIGNING_PASSWORD = 'placeholder' } 'The Android debug key cannot sign the Sales production identity.'
    Invoke-ReleaseRefusal 'production with a keystore inside the repository' @($production) @{ JENTRA_SALES_KEYSTORE = (Join-Path $repo 'build/upload.p12'); JENTRA_SALES_KEY_ALIAS = 'jentra-sales'; JENTRA_SALES_SIGNING_PASSWORD = 'placeholder' } 'Sales release signing material must remain outside the repository.'

    if ($DevelopmentApk) {
        $buildTools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory |
            Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
        if ($null -eq $buildTools) { throw 'Android build tools are required to inspect the development APK.' }
        $aapt = @(Get-ChildItem -LiteralPath $buildTools.FullName -File | Where-Object { $_.Name -in @('aapt2', 'aapt2.exe') })[0].FullName
        $badging = (& $aapt dump badging $DevelopmentApk | Out-String)
        if ($LASTEXITCODE -ne 0 -or $badging -notmatch "package: name='com\.jentra\.sales\.dev'") {
            throw 'SALES_SIGNING_CHECK_FAILED: the debug-signed development release is not com.jentra.sales.dev.'
        }
        Write-Host 'ok - development release keeps com.jentra.sales.dev'
        $passed++
    }
    Write-Host "Sales Android signing checks passed: $passed"
} finally {
    foreach ($name in $signingVariables) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $scratch -Recurse -Force
}
