. (Join-Path $PSScriptRoot 'Get-ProjectLayout.ps1')
$Layout=Get-ProjectLayout
foreach ($Name in @('working_data','workflow_state','migrations','component_data','rules','requirements','docs')) {
  $Relative=[string](Field $Layout.paths $Name '')
  if (-not $Relative -or -not (Test-Path -LiteralPath (ProjectPath $Relative) -PathType Container)) { throw ('Missing configured directory: '+$Name) }
}
$Working=(ProjectPath ([string]$Layout.paths.working_data))+'\'
foreach ($Name in @('workflow_state','migrations','component_data')) {
  if (-not (ProjectPath ([string]$Layout.paths.$Name)).StartsWith($Working,[StringComparison]::OrdinalIgnoreCase)) { throw ('Data path must be inside working_data: '+$Name) }
}
if (-not (Test-Path -LiteralPath (ProjectPath ($Layout.paths.component_data+'/RESULTS.md')) -PathType Leaf)) { throw 'Component RESULTS.md is required.' }
foreach ($Property in $Layout.profiles.PSObject.Properties) {
  $Profile=$Property.Value
  if ($Profile.ready) {
    if (-not (Test-Path -LiteralPath (ProjectPath ([string]$Profile.project)))) { throw ('Missing configured project: '+$Property.Name) }
    if ($Profile.default_target -notin @($Profile.targets) -or @($Profile.artifacts).Count -eq 0) { throw 'Configured build requires target and artifacts.' }
  }
}
Write-Output 'PROJECT_LAYOUT_OK'
