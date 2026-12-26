param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Mode=[string](Field $Request 'operation' 'List')
if ($Mode -notin @('List','Stop')) { throw 'Operation must be List or Stop.' }
$Directory=ProjectPath (SessionTempPath 'processes')
if (-not (Test-Path -LiteralPath $Directory)) { return }
$Labels=@(Field $Request 'labels' @())
foreach ($File in Get-ChildItem -LiteralPath $Directory -Filter '*.json' -File) {
  $Record=[IO.File]::ReadAllText($File.FullName)|ConvertFrom-Json
  $Process=OwnedProcess $Record
  if ($null -eq $Process -or ($Labels.Count -and $Record.label -notin $Labels)) { continue }
  Write-Output ($Record|ConvertTo-Json -Compress)
  if ($Mode -eq 'Stop') { $Process.Kill($true);$Process.WaitForExit(5000)|Out-Null;Write-Output ('STOPPED_OWN_PID='+$Record.pid) }
}
