# Reuse the same project and installed-migration checks as the desktop release.
function Get-JentraAndroidFeatures {
    param(
        [ValidateSet('sales','employee')][string]$Application,
        [string]$ProjectRef, [string]$BackendHistory,
        [switch]$Enrollment, [switch]$FieldSales, [switch]$Orders, [switch]$Delivery
    )
    $options = @()
    if ($Enrollment) { $options += '--mobile-enrollment' }
    if ($FieldSales) { $options += '--field-sales' }
    if ($Orders) { $options += '--order-confirmation' }
    if ($Delivery) { $options += '--delivery-confirmation' }
    if ($options.Count -gt 0 -and !$BackendHistory) { throw 'BACKEND_HISTORY_REQUIRED' }
    $history = if ($BackendHistory) { [IO.Path]::GetFullPath($BackendHistory) } else { '-' }
    $result = & node (Join-Path $PSScriptRoot '../../tools/desktop-release/pilot_features.mjs') $Application $ProjectRef $history @options
    if ($LASTEXITCODE -ne 0 -or !$result) { throw 'Release feature validation failed.' }
    $features = $result | ConvertFrom-Json
    $defines = foreach ($entry in $features.defines.PSObject.Properties) {
        '--dart-define=' + $entry.Name + '=' + $entry.Value.ToString().ToLowerInvariant()
    }
    [pscustomobject]@{ Evidence=$features; Arguments=@($defines) }
}
