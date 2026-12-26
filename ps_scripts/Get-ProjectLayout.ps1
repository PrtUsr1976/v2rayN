. (Join-Path $PSScriptRoot 'Project-Common.ps1')
# Загружает общий layout и проверяет фиксированный временный каталог.
function Get-ProjectLayout {
  $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
  if ($Layout.schema_version -ne 1 -or $Layout.paths.temp_dir -ne 'temp_fldr') { throw 'Invalid layout schema/temp_dir.' }
  foreach ($Property in $Layout.paths.PSObject.Properties) { [void](ProjectPath ([string]$Property.Value)) }
  return $Layout
}
