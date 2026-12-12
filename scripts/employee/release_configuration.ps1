#requires -Version 5.1
# Public client configuration check for the Employee release build. Errors are
# codes only: never a URL, key or file contents.

$script:EmployeeDevelopmentProjectRef = 'xpdoufauvrbdmxgngetv'

function Assert-EmployeeReleaseConfiguration {
    param(
        [string]$Environment,
        [string]$ProjectRef,
        [Parameter(Mandatory = $true)][string]$ConfigurationPath,
        [string]$DevelopmentDefinesPath
    )
    $developmentRef = $script:EmployeeDevelopmentProjectRef
    if ($Environment -cne 'production' -and $Environment -cne 'development') { throw 'ENVIRONMENT_REQUIRED' }
    if ($Environment -ceq 'production') {
        if ([string]::IsNullOrEmpty($ProjectRef)) { throw 'PROJECT_REF_REQUIRED' }
        if ($ProjectRef -ceq $developmentRef) { throw 'DEVELOPMENT_PROJECT_REFUSED' }
        if ($ProjectRef -cnotmatch '^[a-z]{20}$') { throw 'PROJECT_REF_INVALID' }
        $ref = $ProjectRef
    } else {
        if (![string]::IsNullOrEmpty($ProjectRef) -and $ProjectRef -cne $developmentRef) { throw 'DEVELOPMENT_PROJECT_REQUIRED' }
        $ref = $developmentRef
    }
    if (!(Test-Path -LiteralPath $ConfigurationPath -PathType Leaf)) { throw 'CONFIGURATION_REQUIRED' }
    try {
        $configuration = Get-Content -LiteralPath $ConfigurationPath -Raw | ConvertFrom-Json
    } catch { throw 'CONFIGURATION_UNREADABLE' }
    if ($null -eq $configuration) { throw 'CONFIGURATION_REQUIRED' }
    $names = @($configuration.PSObject.Properties.Name)
    if (@($names | Where-Object { $_ -cnotin @('SUPABASE_URL','SUPABASE_PUBLISHABLE_KEY') }).Count -gt 0) {
        throw 'ONLY_PUBLIC_CLIENT_VALUES_ALLOWED'
    }
    $url = $configuration.SUPABASE_URL
    $key = $configuration.SUPABASE_PUBLISHABLE_KEY
    if ($url -isnot [string] -or $url.Length -eq 0) { throw 'SUPABASE_URL_REQUIRED' }
    if ($key -isnot [string] -or $key.Length -eq 0) { throw 'PUBLIC_CLIENT_KEY_REQUIRED' }
    if (!$url.StartsWith('https://',[StringComparison]::Ordinal)) { throw 'HTTPS_REQUIRED' }
    if ($Environment -ceq 'production' -and $url.Contains($developmentRef)) { throw 'DEVELOPMENT_PROJECT_REFUSED' }
    if ($url -cne "https://$ref.supabase.co") { throw 'PROJECT_URL_MISMATCH' }
    if ($key.StartsWith('sb_secret_',[StringComparison]::Ordinal)) { throw 'SECRET_KEY_REFUSED' }
    if ($key.Split('.').Count -eq 3) {
        # Legacy JWT keys: refuse a server key by name; anon JWTs stay unsupported here.
        try {
            $payload = $key.Split('.')[1].Replace('-','+').Replace('_','/')
            $payload += '=' * ((4 - $payload.Length % 4) % 4)
            $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json
            if ($claims.role -ceq 'service_role') { throw 'SECRET_KEY_REFUSED' }
        } catch { if ($_.Exception.Message -ceq 'SECRET_KEY_REFUSED') { throw } }
    }
    # The release build accepts only publishable keys, as before.
    if ($key -cnotmatch '^sb_publishable_[A-Za-z0-9_-]{8,}$') { throw 'PUBLIC_CLIENT_KEY_REQUIRED' }
    if ($Environment -ceq 'production' -and ![string]::IsNullOrEmpty($DevelopmentDefinesPath) -and
        (Test-Path -LiteralPath $DevelopmentDefinesPath -PathType Leaf)) {
        # A publishable key does not name its project; the development project's
        # known key is still refused for production.
        $development = Get-Content -LiteralPath $DevelopmentDefinesPath -Raw | ConvertFrom-Json
        if ($development.SUPABASE_PUBLISHABLE_KEY -ceq $key) { throw 'DEVELOPMENT_PROJECT_REFUSED' }
    }
    return $ref
}
