param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
foreach ($Path in @($Request.paths)) {
  $File=ActionFilePath $Request $Path
  [pscustomobject]@{path=$Path;bytes=(Get-Item -LiteralPath $File).Length;sha256=(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash}|ConvertTo-Json -Compress
}
