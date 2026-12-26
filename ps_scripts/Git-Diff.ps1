param($Request,[string[]]$Paths=@(),[switch]$CheckWhitespace)
. (Join-Path $PSScriptRoot 'Git-Common.ps1')
# Git metadata is UTF-8; hunk bodies retain the original file bytes.
$Prefix=@('--no-pager','diff','--no-renames','--no-color','--no-ext-diff','--no-textconv','--no-relative')
if (Field $Request 'cached' $false) { $Prefix+='--cached' }
if ($CheckWhitespace) { $Prefix=@('-c','core.whitespace=blank-at-eol,space-before-tab,cr-at-eol')+$Prefix }
$Metadata=@(GitPathBatches ($Prefix+@('--raw','-z','--no-abbrev')) $Paths) -join ''
$Tokens=$Metadata.Split([char]0)
$Declared=@{}
$ManifestFile=ProjectPath 'TEMPLATE_MANIFEST.json'
if (Test-Path -LiteralPath $ManifestFile -PathType Leaf) {
  $Manifest=[IO.File]::ReadAllText($ManifestFile,$Utf8)|ConvertFrom-Json
  foreach ($Entry in $Manifest.files) { $Declared[[string]$Entry.path]=[string](Field $Entry 'encoding' '') }
}
function DiffBlob([string]$ObjectId,[string]$Mode) {
  if ($ObjectId -match '^0+$' -or $Mode -in @('000000','160000')) { return ,([byte[]]@()) }
  return ,([byte[]](GitResult @('cat-file','blob',$ObjectId) -RawStdout).stdout_bytes)
}
function DiffEncoding([byte[]]$Bytes,[string]$Path) {
  try { [void]$Utf8.GetString($Bytes);return $Utf8 } catch [Text.DecoderFallbackException] {}
  $Extension=[IO.Path]::GetExtension($Path).ToLowerInvariant()
  if ($Declared[$Path] -eq 'Windows1251' -or $Extension -in @('.pas','.dpr','.dpk','.dfm','.dof','.dproj','.inc','.cfg','.ini','.rc')) {
    $Codec=TextEncoding 'Windows1251'
    [void]$Codec.GetString($Bytes)
    return $Codec
  }
  throw ('Cannot decode diff text: '+$Path+'. Use UTF-8 or declare Windows1251 in TEMPLATE_MANIFEST.json.')
}
function DecodeDiffLine([byte[]]$Bytes,$Primary,$Secondary) {
  try { return $Primary.GetString($Bytes) }
  catch [Text.DecoderFallbackException] { return $Secondary.GetString($Bytes) }
}
$WhitespaceFound=$false
$Seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
for ($Index=0;$Index -lt $Tokens.Length-1;$Index+=2) {
  $Match=[regex]::Match($Tokens[$Index],'^:([0-7]{6}) ([0-7]{6}) ([0-9a-f]{40,64}) ([0-9a-f]{40,64}) ([AMDTUXB])$')
  if (-not $Match.Success -or $Index+1 -ge $Tokens.Length-1) { throw 'Unexpected Git raw diff metadata.' }
  $Path=$Tokens[$Index+1]
  [void](ProjectPath $Path)
  if (-not (GitFileAllowed $Path) -or -not $Seen.Add($Path)) { continue }
  if ($Match.Groups[5].Value -eq 'U') { throw ('Resolve the unmerged Git path before diff: '+$Path) }
  if ($CheckWhitespace) {
    $Check=GitResult ($Prefix+@('--check','--',$Path)) @(0,1,2) -RawStdout
    if ($Check.code -eq 0) { continue }
    $WhitespaceFound=$true
    $Patch=[byte[]]$Check.stdout_bytes
  } else { $Patch=[byte[]](GitResult ($Prefix+@('--patch','--',$Path)) -RawStdout).stdout_bytes }
  # Latin-1 is a reversible byte mapping here, never the source file encoding.
  $Latin=[Text.Encoding]::Latin1
  $Lines=$Latin.GetString($Patch).Split([char]10)
  $HasHunks=$false
  foreach ($Line in $Lines) { if ($Line.StartsWith('@@ ')) { $HasHunks=$true;break } }
  if (-not $HasHunks -and -not $CheckWhitespace) { Write-Output $Utf8.GetString($Patch);continue }
  $OldBytes=if ($CheckWhitespace) { ,([byte[]]@()) } else { DiffBlob $Match.Groups[3].Value $Match.Groups[1].Value }
  if (Field $Request 'cached' $false) { $NewBytes=DiffBlob $Match.Groups[4].Value $Match.Groups[2].Value }
  elseif ($Match.Groups[2].Value -eq '160000') { $NewBytes=[byte[]]@() }
  else {
    $File=ProjectPath $Path
    $NewBytes=[byte[]]@()
    if (Test-Path -LiteralPath $File -PathType Leaf) { $NewBytes=[IO.File]::ReadAllBytes($File) }
  }
  $OldEncoding=DiffEncoding $OldBytes $Path;$NewEncoding=DiffEncoding $NewBytes $Path
  $Text=[Text.StringBuilder]::new();$InHunk=$false
  for ($LineIndex=0;$LineIndex -lt $Lines.Length;$LineIndex++) {
    $Line=$Lines[$LineIndex];$Bytes=$Latin.GetBytes($Line)
    if ($CheckWhitespace) {
      $Decoded=if ($Line.StartsWith('+')) { $NewEncoding.GetString($Bytes) } else { $Utf8.GetString($Bytes) }
    } elseif ($Line.StartsWith('@@ ')) {
      $InHunk=$true
      $Decoded=DecodeDiffLine $Bytes $OldEncoding $NewEncoding
    } elseif ($InHunk -and $Line.StartsWith('-')) { $Decoded=$OldEncoding.GetString($Bytes) }
    elseif ($InHunk -and $Line.StartsWith('+')) { $Decoded=$NewEncoding.GetString($Bytes) }
    elseif ($InHunk -and $Line.StartsWith(' ')) { $Decoded=DecodeDiffLine $Bytes $OldEncoding $NewEncoding }
    else { $Decoded=$Utf8.GetString($Bytes) }
    [void]$Text.Append($Decoded)
    if ($LineIndex -lt $Lines.Length-1) { [void]$Text.Append([char]10) }
  }
  Write-Output $Text.ToString()
}

if ($WhitespaceFound) { throw 'Git whitespace check failed; see the decoded diagnostics above.' }
