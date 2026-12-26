param($Request,[switch]$EmptyDirectories)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Paths=@($Request.paths)
if (-not $Paths.Count) { throw 'Explicit paths required.' }
foreach ($Path in $Paths) {
  $File=ProjectPath $Path
  if ($File -eq $ProjectRoot -or (ProtectedTempFile $Path)) { throw 'Protected path.' }
  $Item=Get-Item -LiteralPath $File -Force
  if ($EmptyDirectories) { if (-not $Item.PSIsContainer -or @(Get-ChildItem -LiteralPath $File -Force).Count) { throw 'Directory must be empty.' } }
  elseif ($Item.PSIsContainer) { throw 'DeleteFiles accepts files only.' }
}
foreach ($Path in $Paths) { Remove-Item -LiteralPath (ProjectPath $Path) -Force;Write-Output ('DELETED '+$Path) }
