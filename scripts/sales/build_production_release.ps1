#requires -Version 5.1
# Builds the signed Sales production App Bundle and ARM64 APK (com.jentra.sales)
# from an explicit production configuration, then checks the signer, package,
# version, ABI and alignment. The owner runs it. It never creates a key, never
# publishes to Play and never contacts a Supabase project.
param(
    # JSON with only SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY of the production project.
    [Parameter(Mandatory)][string]$ConfigurationFile,
    # The production project ref; the configuration URL must name exactly this project.
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]{20}$')][string]$ProductionProjectRef,
    # The owner's PKCS12 upload keystore, stored outside the repository.
    [Parameter(Mandatory)][string]$KeystorePath,
    # SHA-256 of the upload certificate, as keytool -list -v prints it.
    [Parameter(Mandatory)][ValidatePattern('^([A-Fa-f0-9]{2}:?){32}$')][string]$CertificateSha256,
    [string]$KeyAlias = 'jentra-sales',
    [string]$FlutterSdk = 'C:/src/flutter',
    [string]$AndroidSdk = "$env:LOCALAPPDATA/Android/Sdk",
    [string]$JavaExecutable = 'C:/Program Files/Android/Android Studio/jbr/bin/java.exe',
    [ValidateSet(1024,1536,2048)]
    [int]$GradleHeapMb = 1024,
    [switch]$EnableMobileEnrollment,
    [switch]$EnableFieldSales,
    [switch]$EnableOrderConfirmation,
    [switch]$EnableDeliveryConfirmation,
    [string]$BackendHistory,
    [switch]$ApkOnly
)
$ErrorActionPreference = 'Stop'
$developmentProjectRef = 'xpdoufauvrbdmxgngetv'
$applicationId = 'com.jentra.sales'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$appRoot = Join-Path $repoRoot 'apps/jentra_sales'
function Test-InsideRepository([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\','/')
    $root = $repoRoot.TrimEnd('\','/')
    return $full.Equals($root,[StringComparison]::OrdinalIgnoreCase) -or
        $full.StartsWith($root + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)
}
if ($ProductionProjectRef -eq $developmentProjectRef) { throw 'The production project ref must not be the development project.' }
$keyPath = [IO.Path]::GetFullPath($KeystorePath)
if (Test-InsideRepository $keyPath) { throw 'Release signing material must remain outside the repository.' }
if ([IO.Path]::GetFileName($keyPath) -ieq 'debug.keystore' -or $KeyAlias -ieq 'androiddebugkey') {
    throw 'The Android debug key cannot sign the Sales production identity.'
}
$expectedFingerprint = $CertificateSha256.Replace(':','').ToLowerInvariant()
$configurationPath = [IO.Path]::GetFullPath($ConfigurationFile)
$dart = Join-Path $FlutterSdk 'bin/cache/dart-sdk/bin/dart.exe'
$flutter = Join-Path $FlutterSdk 'bin/cache/flutter_tools.snapshot'
$buildTools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if ($null -eq $buildTools) { throw 'Android build tools are required.' }
$apksigner = Join-Path $buildTools.FullName 'lib/apksigner.jar'
$aapt = Join-Path $buildTools.FullName 'aapt2.exe'
$zipalign = Join-Path $buildTools.FullName 'zipalign.exe'
$javaBin = [IO.Path]::GetDirectoryName($JavaExecutable)
$keytool = Join-Path $javaBin 'keytool.exe'
$jarsigner = Join-Path $javaBin 'jarsigner.exe'
foreach ($required in @($keyPath,$configurationPath,$dart,$flutter,$apksigner,$aapt,$zipalign,$JavaExecutable,$keytool,$jarsigner)) {
    if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "Release input is unavailable: $required" }
}
. (Join-Path $repoRoot 'scripts/android/assert_flutter_apk_abi.ps1')

# The configuration must name the production project explicitly and hold only
# its public client values. The development defines are never accepted.
$publicConfiguration = Get-Content -LiteralPath $configurationPath -Raw | ConvertFrom-Json
if (@($publicConfiguration.PSObject.Properties.Name | Where-Object { $_ -notin @('SUPABASE_URL','SUPABASE_PUBLISHABLE_KEY') }).Count -gt 0 -or
    $publicConfiguration.SUPABASE_URL -cne "https://$ProductionProjectRef.supabase.co" -or
    $publicConfiguration.SUPABASE_PUBLISHABLE_KEY -notmatch '^sb_publishable_[A-Za-z0-9_-]+$') {
    throw 'Release build requires the named production project and its public publishable key only.'
}
$publicConfiguration = $null
. (Join-Path $PSScriptRoot '../android/pilot_features.ps1')
$pilot = Get-JentraAndroidFeatures sales $ProductionProjectRef $BackendHistory -Enrollment:$EnableMobileEnrollment `
    -FieldSales:$EnableFieldSales -Orders:$EnableOrderConfirmation -Delivery:$EnableDeliveryConfirmation

$pubspec = Get-Content -LiteralPath (Join-Path $appRoot 'pubspec.yaml') -Raw
if ($pubspec -notmatch '(?m)^version:\s*([0-9.]+)\+([0-9]+)\s*$') { throw 'Explicit app version is required.' }
$version = $Matches[1]
$buildNumber = [int]$Matches[2]
$output = Join-Path $appRoot "build/deliverables/sales-$version+$buildNumber"
if (Test-Path -LiteralPath $output) { throw "Release output already exists; keep it and bump the version: $output" }

# Resolve exactly the locked dependency graph before the password enters the process.
Push-Location -LiteralPath $repoRoot
try {
    & $dart $flutter --suppress-analytics pub get --offline --enforce-lockfile
    if ($LASTEXITCODE -ne 0) { throw 'Locked offline release dependencies could not be resolved.' }
} finally { Pop-Location }

$securePassword = if ($env:JENTRA_SALES_SIGNING_PASSWORD) {
    ConvertTo-SecureString -String $env:JENTRA_SALES_SIGNING_PASSWORD -AsPlainText -Force
} else {
    Read-Host -AsSecureString 'Sales upload keystore password'
}
$passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
$saved = @{}
foreach ($name in @('JENTRA_SALES_KEYSTORE','JENTRA_SALES_KEY_ALIAS','JENTRA_SALES_SIGNING_PASSWORD','GRADLE_OPTS','JAVA_HOME')) {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $env:JENTRA_SALES_KEYSTORE = $keyPath
    $env:JENTRA_SALES_KEY_ALIAS = $KeyAlias
    $env:JENTRA_SALES_SIGNING_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
    $env:JAVA_HOME = [IO.Path]::GetDirectoryName($javaBin)
    # A one-shot Gradle process must not retain signing credentials after the build.
    $env:GRADLE_OPTS = '-Dorg.gradle.daemon=false -Dorg.gradle.workers.max=1 "-Dorg.gradle.java.home=' + $env:JAVA_HOME + '" -Dorg.gradle.jvmargs="-Xmx' + $GradleHeapMb + 'm -XX:MaxMetaspaceSize=640m -XX:ReservedCodeCacheSize=96m -XX:ActiveProcessorCount=2"'
    $common = @('--release','--no-pub','--android-project-arg=jentraProductionSigning=true',
        '--android-project-arg=kotlin.compiler.execution.strategy=in-process',"--dart-define-from-file=$configurationPath")
    $common += $pilot.Arguments
    Push-Location -LiteralPath $appRoot
    try {
        if (!$ApkOnly) {
            & $dart $flutter build appbundle @common --target-platform=android-arm,android-arm64
            if ($LASTEXITCODE -ne 0) { throw 'Signed Android bundle build failed.' }
        }
        & $dart $flutter build apk @common --target-platform=android-arm64
        if ($LASTEXITCODE -ne 0) { throw 'Signed ARM64 APK build failed.' }
    } finally { Pop-Location }
    $env:JENTRA_SALES_SIGNING_PASSWORD = $saved['JENTRA_SALES_SIGNING_PASSWORD']

    New-Item -ItemType Directory -Path $output | Out-Null
    $apk = Join-Path $appRoot 'build/app/outputs/flutter-apk/app-release.apk'
    Assert-FlutterApkAbi -Path $apk -Abi 'arm64-v8a'
    $signatureLog = Join-Path $output 'apk-signature.log'
    & $JavaExecutable -jar $apksigner verify --verbose --print-certs $apk *> $signatureLog
    if ($LASTEXITCODE -ne 0) { throw 'Production-identity APK signature verification failed.' }
    $signature = Get-Content -LiteralPath $signatureLog -Raw
    $fingerprint = [regex]::Match($signature,'certificate SHA-256 digest: ([a-f0-9]+)').Groups[1].Value
    if ($fingerprint -ne $expectedFingerprint -or $signature -match 'CN=Android Debug') { throw 'APK signer differs from the owner upload key.' }
    & $zipalign -c -P 16 -v 4 $apk *> (Join-Path $output 'apk-alignment.log')
    if ($LASTEXITCODE -ne 0) { throw 'APK alignment verification failed.' }
    $badging = (& $aapt dump badging $apk) -join "`n"
    if ($LASTEXITCODE -ne 0 -or $badging -notmatch "package: name='com\.jentra\.sales' versionCode='$buildNumber' versionName='$([regex]::Escape($version))'" -or $badging -match 'application-debuggable') {
        throw 'Unexpected APK version or identity.'
    }
    $artifacts = @()
    $apkCopy = Join-Path $output "Jentra-Sales-$version-arm64-signed.apk"
    Copy-Item -LiteralPath $apk -Destination $apkCopy
    $artifacts += [ordered]@{file=[IO.Path]::GetFileName($apkCopy);sha256=(Get-FileHash -LiteralPath $apkCopy -Algorithm SHA256).Hash.ToLowerInvariant()}
    if (!$ApkOnly) {
        $bundle = Join-Path $appRoot 'build/app/outputs/bundle/release/app-release.aab'
        $bundleSignatureLog = Join-Path $output 'bundle-signature.log'
        & $jarsigner '-J-Duser.language=en' -verify $bundle *> $bundleSignatureLog
        if ($LASTEXITCODE -ne 0 -or (Get-Content -LiteralPath $bundleSignatureLog -Raw) -notmatch 'jar verified\.') {
            throw 'Bundle signature integrity verification failed.'
        }
        $bundleCert = & $keytool '-J-Duser.language=en' -printcert -jarfile $bundle 2>&1
        if ($LASTEXITCODE -ne 0) { throw 'Bundle signer certificate could not be read.' }
        $bundleFingerprint = [regex]::Match(($bundleCert -join "`n"),'SHA256:\s*([A-Fa-f0-9:]+)').Groups[1].Value.Replace(':','').ToLowerInvariant()
        if ($bundleFingerprint -ne $expectedFingerprint) { throw 'Bundle signer differs from the owner upload key.' }
        $bundleCopy = Join-Path $output "Jentra-Sales-$version-signed.aab"
        Copy-Item -LiteralPath $bundle -Destination $bundleCopy
        $artifacts += [ordered]@{file=[IO.Path]::GetFileName($bundleCopy);sha256=(Get-FileHash -LiteralPath $bundleCopy -Algorithm SHA256).Hash.ToLowerInvariant()}
    }
    $report = [ordered]@{builtAtUtc=[DateTime]::UtcNow.ToString('o');version=$version;buildNumber=$buildNumber;
        applicationId=$applicationId;productionProjectRef=$ProductionProjectRef;uploadCertificateSha256=$fingerprint;buildFeatures=$pilot.Evidence;
        commit=(& git -C $repoRoot rev-parse HEAD);artifacts=@($artifacts);storePublication=$false;actualDeviceAcceptance=$false}
    [IO.File]::WriteAllText((Join-Path $output 'release-manifest.json'),($report | ConvertTo-Json -Depth 5) + [Environment]::NewLine,[Text.UTF8Encoding]::new($false))
    $report | ConvertTo-Json -Depth 5
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
    $securePassword.Dispose()
}
