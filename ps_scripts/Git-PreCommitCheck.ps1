param($Request)
. (Join-Path $PSScriptRoot 'Git-Common.ps1')
AssertGitRoot
$Text=(GitResult @('ls-files','--stage','-z')).stdout
foreach ($Entry in $Text.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)) {
  $Tab=$Entry.IndexOf([char]9)
  if ($Tab -lt 0) { throw 'Malformed tracked entry.' }
  $Path=$Entry.Substring($Tab+1)
  if ($Entry -match '^160000 ') {
    if ($Path -cne 'v2rayN/GlobalHotKeys') { throw 'Only the existing GlobalHotKeys submodule is allowed.' }
    $Declared=(GitResult @('config','--file',(ProjectPath '.gitmodules'),'--get','submodule.v2rayN/GlobalHotKeys.path')).stdout.Trim()
    if ($Declared -cne $Path) { throw 'The GlobalHotKeys gitlink must match .gitmodules.' }
    continue
  }
  if (-not (GitFileAllowed $Path)) { throw ('Forbidden tracked file: '+$Path) }
}
$Manifest=[IO.File]::ReadAllText((ProjectPath 'TEMPLATE_MANIFEST.json'))|ConvertFrom-Json
$Reference=@($Manifest.files|Where-Object {(Field $_ 'reference_only' $false) -or (Field $_ 'source_copy' $false)}|ForEach-Object {$_.path})
$Changed=(GitResult @('diff','--cached','--name-only','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
$Own=@($Changed|Where-Object {$_ -notin $Reference})
if ($Own.Count) { & (Join-Path $PSScriptRoot 'Git-Diff.ps1') -Request ([pscustomobject]@{cached=$true}) -Paths $Own -CheckWhitespace }
Write-Output 'GIT_PRECOMMIT_OK'
