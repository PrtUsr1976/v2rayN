param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Paths=@(Field $Request 'paths' @())
if (-not $Paths.Count) { $Paths=@(ProjectFiles 'ps_scripts' | Where-Object Extension -eq '.ps1' | ForEach-Object { $_.FullName.Substring($ProjectRoot.Length+1) }) }
foreach ($Path in $Paths) {
  $File=ProjectPath $Path
  if ([IO.Path]::GetExtension($File) -ne '.ps1') { throw 'PowerShell sources only.' }
  $Tokens=$null;$Errors=$null
  [void][Management.Automation.Language.Parser]::ParseFile($File,[ref]$Tokens,[ref]$Errors)
  if ($Errors.Count) { throw ($Path+': '+$Errors[0].Message) }
}
Write-Output ('SCRIPT_CHECK_OK count='+$Paths.Count)
