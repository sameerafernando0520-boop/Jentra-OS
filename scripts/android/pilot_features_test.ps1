#requires -Version 5.1
# Exercise the actual PowerShell to Node to Flutter handoff with synthetic
# history. This never invokes Flutter, connects to a project or touches a key.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'pilot_features.ps1')
$project = 'abcdefghijklmnopqrst'
$database = Join-Path $PSScriptRoot '../../supabase'
$history = Join-Path ([IO.Path]::GetTempPath()) ("Jentra fixture " + [guid]::NewGuid() + ".json")
try {
    $installed = @(Get-ChildItem -LiteralPath (Join-Path $database 'migrations') -Filter '*.sql' -File |
        ForEach-Object { $_.Name })
    $installed += '20261221000500_enrollment_review.sql'
    $fixture = @{ projectRef = $project; installed = $installed }
    [IO.File]::WriteAllText($history, ($fixture | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    $off = Get-JentraAndroidFeatures sales $project
    if ($off.Arguments.Count -ne 4 -or @($off.Arguments -notmatch '=false$').Count -or $off.Evidence.required.Count) {
        throw 'Sales features must start disabled.'
    }
    $app = Get-JentraAndroidFeatures employee $project $history -Enrollment
    if ($app.Arguments.Count -ne 1 -or $app.Arguments[0] -cne '--dart-define=JENTRA_MOBILE_ENROLLMENT_CANDIDATE=true') {
        throw 'Employee must receive only the enrollment define.'
    }
    $all = Get-JentraAndroidFeatures sales $project $history -FieldSales -Enrollment -Orders -Delivery
    $names = @('JENTRA_MOBILE_ENROLLMENT_CANDIDATE', 'FIELD_SALES_CANDIDATE_ENABLED',
        'FIELD_SALES_EMAIL_CONFIRMATION_ENABLED', 'FIELD_SALES_DELIVERY_CONFIRMATION_ENABLED')
    foreach ($name in $names) {
        if ($all.Arguments -cnotcontains "--dart-define=$name=true") { throw "Missing compiler option for $name" }
    }
    if ($all.Evidence.required -cnotcontains '20261221000500_enrollment_review.sql') {
        throw 'The Sales manifest omitted the enrollment review dependency.'
    }
    $refused = $false
    try { Get-JentraAndroidFeatures employee $project -Enrollment }
    catch { $refused = $_.Exception.Message -ceq 'BACKEND_HISTORY_REQUIRED' }
    if (!$refused) { throw 'Enrollment requires a reviewed history file.' }
    Write-Output 'Android pilot arguments and manifest checks passed using synthetic history.'
} finally {
    if (Test-Path -LiteralPath $history -PathType Leaf) { Remove-Item -LiteralPath $history -Force }
}
