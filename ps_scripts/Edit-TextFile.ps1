param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
# Декодирует только UTF-8 Base64 из JSON.
function DecodeText($Object,[string]$Name) {
  $PathField=$Name.Replace('_base64','_path')
  $TextInputPath=[string](Field $Object $PathField '')
  if ($TextInputPath) {
    if (Field $Object $Name '') { throw 'Choose a file or Base64 input, not both.' }
    $File=ProjectPath $TextInputPath
    if ((Get-Item -LiteralPath $File).Length -gt 32MB) { throw 'Text input exceeds 32 MiB.' }
    return $Utf8.GetString([IO.File]::ReadAllBytes($File))
  }
  return $Utf8.GetString([Convert]::FromBase64String([string](Field $Object $Name '')))
}
foreach ($Op in @($Request.operations)) {
  $Path=[string]$Op.path;$File=ActionFilePath $Request $Path $true
  if (WorkflowLockFile $File) { throw 'Workflow locks are protected service files.' }
  $Encoding=[string](Field $Op 'encoding' 'Utf8');$Eol=[string](Field $Op 'eol' 'CRLF')
  if ($Eol -notin @('LF','CRLF')) { throw 'Supported EOL values: LF, CRLF.' }
  $Kind=[string]$Op.kind
  if ($Kind -eq 'Create') {
    if (Test-Path -LiteralPath $File) { throw 'File exists.' }
    $Text=DecodeText $Op 'content_base64'
  } else {
    $ExpectedHash=[string](Field $Op 'expected_sha256' '')
    if ($ExpectedHash -notmatch '^[A-Fa-f0-9]{64}$' -or (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -ine $ExpectedHash) { throw ('File version changed or expected_sha256 is missing: '+$Path) }
    $Text=(TextEncoding $Encoding).GetString([IO.File]::ReadAllBytes($File))
    $Old=DecodeText $Op 'old_text_base64';$New=DecodeText $Op 'new_text_base64'
    switch ($Kind) {
      'Replace' {
        if (-not $Old) { throw 'Empty old text forbidden.' }
        if ([regex]::Matches($Text,[regex]::Escape($Old)).Count -ne [int](Field $Op 'expected_count' 1)) { throw 'Replacement count differs.' }
        $Text=$Text.Replace($Old,$New)
      }
      'Append' { $Text+=DecodeText $Op 'content_base64' }
      'ReplaceSection' {
        $Start=DecodeText $Op 'start_text_base64';$End=DecodeText $Op 'end_text_base64'
        if (-not $Start -or -not $End -or [regex]::Matches($Text,[regex]::Escape($Start)).Count -ne 1 -or [regex]::Matches($Text,[regex]::Escape($End)).Count -ne 1) { throw 'Section markers must be unique.' }
        $A=$Text.IndexOf($Start)+$Start.Length;$B=$Text.IndexOf($End,$A)
        if ($B -lt $A) { throw 'Section order invalid.' }
        $Text=$Text.Substring(0,$A)+(DecodeText $Op 'content_base64')+$Text.Substring($B)
      }
      'Overwrite' { $Text=DecodeText $Op 'content_base64' }
      default { throw 'Supported edit kinds: Create, Overwrite, Replace, Append, ReplaceSection.' }
    }
    [void](TextEncoding $Encoding).GetBytes($Text)
    BackupActionText $Request $Path
  }
  SaveActionText $Request $Path $Text $Encoding $Eol
  Write-Output ('EDIT_OK '+$Path)
}
