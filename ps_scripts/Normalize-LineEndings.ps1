param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
foreach ($Path in @($Request.paths)) {
  $Encoding=[string](Field $Request 'encoding' 'Utf8')
  $Text=(TextEncoding $Encoding).GetString([IO.File]::ReadAllBytes((ProjectPath $Path)))
  BackupText $Path
  SaveText $Path $Text $Encoding ([string](Field $Request 'eol' 'CRLF'))
  Write-Output ('EOL_OK '+$Path)
}
