param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Patterns=@(Field $Request 'patterns' @('*'))
ProjectFiles ([string](Field $Request 'path' '.')) | Where-Object {
  $Name=$_.Name
  @($Patterns | Where-Object { $Name -like $_ }).Count -gt 0
} | Select-Object -First 2000 | ForEach-Object { $_.FullName.Substring($ProjectRoot.Length+1) }
