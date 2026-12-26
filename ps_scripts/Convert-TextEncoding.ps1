param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$From=[string]$Request.from_encoding;$To=[string]$Request.to_encoding
foreach ($Path in @($Request.paths)) {
  $File=ProjectPath $Path
  $Text=(TextEncoding $From).GetString([IO.File]::ReadAllBytes($File))
  if ($Text.StartsWith([string][char]0xFEFF, [StringComparison]::Ordinal)) { $Text=$Text.Substring(1) }
  [void](TextEncoding $To).GetBytes($Text)
  BackupText $Path
  SaveText $Path $Text $To ([string](Field $Request 'eol' 'CRLF'))
  Write-Output ('ENCODING_OK '+$Path+' '+$From+' -> '+$To)
}
