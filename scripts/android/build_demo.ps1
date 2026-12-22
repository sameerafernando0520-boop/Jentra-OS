#requires -Version 5.1
# Standalone synthetic Employee and Sales APKs, for a local x86_64 emulator.
# No hosted project, production credentials or release signing inputs.
[CmdletBinding()]
param(
    [string]$FlutterRoot = 'C:\src\flutter',
    [string]$AndroidSdk = (Join-Path $env:LOCALAPPDATA 'Android\Sdk'),
    [string]$JavaHome = $env:JAVA_HOME
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$dart = Join-Path $FlutterRoot 'bin/cache/dart-sdk/bin/dart.exe'
$tool = Join-Path $FlutterRoot 'bin/cache/flutter_tools.snapshot'
$packages = '--packages=' + (Join-Path $FlutterRoot 'packages/flutter_tools/.dart_tool/package_config.json')
. (Join-Path $PSScriptRoot 'assert_flutter_apk_abi.ps1')
$tools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (!$JavaHome -or !$tools) { throw 'JDK 17 and Android build tools are required.' }
$aapt = Join-Path $tools.FullName 'aapt2.exe'
$java = Join-Path $JavaHome 'bin/java.exe'
$apksigner = Join-Path $tools.FullName 'lib/apksigner.jar'
$out = Join-Path $repo 'build/android-demo'
New-Item -Path $out -ItemType Directory -Force | Out-Null
$report = [ordered]@{ syntheticOnly = $true; abi = 'x86_64'; builtAtUtc = [DateTime]::UtcNow.ToString('o') }
$saved = @{}
foreach ($key in 'JAVA_HOME','ANDROID_HOME','ANDROID_SDK_ROOT','GRADLE_OPTS','DART_SUPPRESS_ANALYTICS','FLUTTER_SUPPRESS_ANALYTICS') {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
}
try {
    $env:JAVA_HOME = $JavaHome
    $env:ANDROID_HOME = $AndroidSdk
    $env:ANDROID_SDK_ROOT = $AndroidSdk
    $env:DART_SUPPRESS_ANALYTICS = 'true'
    $env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
    $env:GRADLE_OPTS = '-Dorg.gradle.daemon=false -Dorg.gradle.workers.max=1 "-Dorg.gradle.java.home=' + $JavaHome + '" -Dorg.gradle.jvmargs="-Xmx1280m -XX:MaxMetaspaceSize=608m -XX:ReservedCodeCacheSize=96m -XX:ActiveProcessorCount=2"'
    foreach ($app in 'employee','sales') {
        $project = Join-Path $repo "apps/jentra_$app"
        $id = "com.jentra.$app.dev"
        $target = if ($app -eq 'employee') { 'test/employee_demo_main.dart' } else { 'lib/main.dart' }
        Push-Location -LiteralPath $project
        try {
            Write-Output "Building $id from $target for the demo emulator."
            & $dart $packages $tool build apk --release --no-pub --target-platform=android-x64 "--target=$target" --android-project-arg=jentraDevelopmentRelease=true --android-project-arg=kotlin.compiler.execution.strategy=in-process
            if ($LASTEXITCODE -ne 0) { throw "Could not compile $id" }
        } finally { Pop-Location }
        $source = Join-Path $project 'build/app/outputs/flutter-apk/app-release.apk'
        Assert-FlutterApkAbi -Path $source -Abi 'x86_64'
        $result = & $aapt dump badging $source
        if ($LASTEXITCODE -ne 0 -or !$result[0].StartsWith("package: name='$id' ")) { throw "Expected the $id development package." }
        & $java -jar $apksigner verify $source
        if ($LASTEXITCODE -ne 0) { throw "Invalid development signature for $id" }
        $relative = "build/android-demo/$app.apk"
        $artifact = Join-Path $repo $relative
        Copy-Item -LiteralPath $source -Destination $artifact -Force
        $report[$app] = [ordered]@{
            apk = $relative; applicationId = $id; entrypoint = $target
            sha256 = (Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    $manifest = Join-Path $out 'manifest.json'
    [IO.File]::WriteAllText($manifest, ($report | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
    Write-Output "Demo packages verified. Manifest saved to $manifest"
} finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
}
