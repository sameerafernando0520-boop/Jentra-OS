#requires -Version 5.1
# Synthetic files only. Never opens a real signing directory, configuration or
# SDK, and never builds: every build-script call here stops before any tool.
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../release_configuration.ps1')))
$buildScript = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../build_production_release.ps1'))
$outside = Join-Path ([IO.Path]::GetTempPath()) ('jentra-employee-config-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $outside | Out-Null
$results = New-Object 'Collections.Generic.List[object]'
function Check([string]$Name,[bool]$Passed) {
    if (!$Passed) { throw ('RELEASE_CONFIGURATION_CHECK_FAILED: ' + $Name) }
    $results.Add([ordered]@{name=$Name;passed=$true})
}
function Fails([scriptblock]$Action) {
    try { & $Action | Out-Null; return '' } catch { return $_.Exception.Message }
}
function Join-Key([string[]]$Parts) { return ($Parts -join '_') }
function Base64Url([string]$Text) {
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text)).TrimEnd('=').Replace('+','-').Replace('/','_')
}
$developmentRef = 'xpdoufauvrbdmxgngetv'
$productionRef = 'abcdefghijklmnopqrst'
$otherRef = 'tsrqponmlkjihgfedcba'
$productionKey = Join-Key @('sb','publishable','syntheticProductionKey')
$developmentKey = Join-Key @('sb','publishable','syntheticDevelopmentKey')
$developmentDefines = Join-Path $outside 'development.json'
[IO.File]::WriteAllText($developmentDefines,(@{SUPABASE_URL="https://$developmentRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$developmentKey} | ConvertTo-Json))
$counter = 0
function Config([hashtable]$Values) {
    $script:counter++
    $path = Join-Path $outside "config-$script:counter.json"
    [IO.File]::WriteAllText($path,($Values | ConvertTo-Json))
    return $path
}
function Verify([string]$Environment,[string]$ProjectRef,[string]$Path) {
    return Assert-EmployeeReleaseConfiguration -Environment $Environment -ProjectRef $ProjectRef -ConfigurationPath $Path -DevelopmentDefinesPath $developmentDefines
}
try {
    $development = Config @{SUPABASE_URL="https://$developmentRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$developmentKey}
    $production = Config @{SUPABASE_URL="https://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$productionKey}
    Check 'development is accepted for the development project' ((Verify 'development' '' $development) -ceq $developmentRef)
    Check 'development accepts its own ref when named' ((Verify 'development' $developmentRef $development) -ceq $developmentRef)
    Check 'production is accepted when named with its ref' ((Verify 'production' $productionRef $production) -ceq $productionRef)
    Check 'a missing environment is refused' ((Fails { Verify '' $productionRef $production }) -ceq 'ENVIRONMENT_REQUIRED')
    Check 'production without a ref is refused' ((Fails { Verify 'production' '' $production }) -ceq 'PROJECT_REF_REQUIRED')
    Check 'a malformed ref is refused' ((Fails { Verify 'production' 'Not-A-Ref' $production }) -ceq 'PROJECT_REF_INVALID')
    Check 'production with the development ref is refused' ((Fails { Verify 'production' $developmentRef $development }) -ceq 'DEVELOPMENT_PROJECT_REFUSED')
    Check 'production with development values is refused' ((Fails { Verify 'production' $productionRef $development }) -ceq 'DEVELOPMENT_PROJECT_REFUSED')
    $devKeyOnly = Config @{SUPABASE_URL="https://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$developmentKey}
    Check 'production with the development publishable key is refused' ((Fails { Verify 'production' $productionRef $devKeyOnly }) -ceq 'DEVELOPMENT_PROJECT_REFUSED')
    Check 'development never accepts a production project' ((Fails { Verify 'development' '' $production }) -ceq 'PROJECT_URL_MISMATCH')
    Check 'development refuses a production ref' ((Fails { Verify 'development' $productionRef $production }) -ceq 'DEVELOPMENT_PROJECT_REQUIRED')
    $otherUrl = Config @{SUPABASE_URL="https://$otherRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$productionKey}
    Check 'a URL for another project is refused' ((Fails { Verify 'production' $productionRef $otherUrl }) -ceq 'PROJECT_URL_MISMATCH')
    $anonOther = Config @{SUPABASE_URL="https://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=((Base64Url '{"alg":"HS256"}') + '.' + (Base64Url ('{"role":"anon","ref":"' + $otherRef + '"}')) + '.c2ln')}
    Check 'a key that is not a publishable key for the project is refused' ((Fails { Verify 'production' $productionRef $anonOther }) -ceq 'PUBLIC_CLIENT_KEY_REQUIRED')
    $serviceRole = Config @{SUPABASE_URL="https://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=((Base64Url '{"alg":"HS256"}') + '.' + (Base64Url ('{"role":"service_role","ref":"' + $productionRef + '"}')) + '.c2ln')}
    Check 'a service_role key is refused' ((Fails { Verify 'production' $productionRef $serviceRole }) -ceq 'SECRET_KEY_REFUSED')
    $secret = Config @{SUPABASE_URL="https://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=(Join-Key @('sb','secret','syntheticValue'))}
    Check 'a secret key is refused' ((Fails { Verify 'production' $productionRef $secret }) -ceq 'SECRET_KEY_REFUSED')
    $http = Config @{SUPABASE_URL="http://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$productionKey}
    Check 'a non-HTTPS URL is refused' ((Fails { Verify 'production' $productionRef $http }) -ceq 'HTTPS_REQUIRED')
    $slash = Config @{SUPABASE_URL="https://$productionRef.supabase.co/";SUPABASE_PUBLISHABLE_KEY=$productionKey}
    Check 'a URL with a path is refused' ((Fails { Verify 'production' $productionRef $slash }) -ceq 'PROJECT_URL_MISMATCH')
    $extra = Config @{SUPABASE_URL="https://$productionRef.supabase.co";SUPABASE_PUBLISHABLE_KEY=$productionKey;SERVER_VALUE='synthetic'}
    Check 'values other than the public client pair are refused' ((Fails { Verify 'production' $productionRef $extra }) -ceq 'ONLY_PUBLIC_CLIENT_VALUES_ALLOWED')
    $noUrl = Config @{SUPABASE_PUBLISHABLE_KEY=$productionKey}
    Check 'a missing URL is refused' ((Fails { Verify 'production' $productionRef $noUrl }) -ceq 'SUPABASE_URL_REQUIRED')
    $noKey = Config @{SUPABASE_URL="https://$productionRef.supabase.co"}
    Check 'a missing key is refused' ((Fails { Verify 'production' $productionRef $noKey }) -ceq 'PUBLIC_CLIENT_KEY_REQUIRED')
    Check 'a missing configuration file is refused' ((Fails { Verify 'production' $productionRef (Join-Path $outside 'absent.json') }) -ceq 'CONFIGURATION_REQUIRED')
    $refusal = Fails { Verify 'production' $productionRef $devKeyOnly }
    Check 'error codes never carry the key' ($refusal -notmatch 'synthetic')

    # The build script itself: it must stop on the configuration before any tool.
    $common = @{SigningDirectory=(Join-Path $outside 'signing');FlutterSdk=(Join-Path $outside 'flutter');AndroidSdk=(Join-Path $outside 'android-sdk')}
    Check 'the build script refuses to run without an environment' ((Fails { & $buildScript @common -ConfigurationFile $production }) -like 'ENVIRONMENT_REQUIRED*')
    Check 'the build script needs an explicit production configuration file' ((Fails { & $buildScript @common -Environment production -ProjectRef $productionRef }) -like 'INPUT_FILE_REQUIRED*')
    Check 'the build script needs a production ref' ((Fails { & $buildScript @common -Environment production -ConfigurationFile $production }) -ceq 'PROJECT_REF_REQUIRED')
    $checkedIn = Join-Path $repo 'apps/jentra_sales/config/development.json'
    Check 'the build script refuses the checked-in development values for production' ((Fails { & $buildScript @common -Environment production -ProjectRef $productionRef -ConfigurationFile $checkedIn }) -ceq 'DEVELOPMENT_PROJECT_REFUSED')
    # Valid inputs pass the configuration check and stop at the missing synthetic SDK.
    foreach ($case in @(@{Environment='development';ConfigurationFile=$development},
        @{Environment='production';ProjectRef=$productionRef;ConfigurationFile=$production})) {
        $message = Fails { & $buildScript @common @case }
        Check "the build script passes a valid $($case.Environment) configuration" ($message -ne '' -and $message -cnotmatch '^[A-Z_]+(:|$)')
    }
    [ordered]@{status='passed';syntheticOnly=$true;buildInvoked=$false;checks=$results} | ConvertTo-Json -Depth 5
} finally {
    Remove-Item -LiteralPath $outside -Recurse -Force
}
