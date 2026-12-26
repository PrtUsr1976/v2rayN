param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Pattern=[string](Field $Request 'pattern' '')
$Skip=[int](Field $Request 'skip' 0);$First=[int](Field $Request 'first' 250);$Context=[int](Field $Request 'context' 2)
if ($Skip -eq -1) {$Skip=0}
if ($Skip -lt 0 -or $First -lt 1 -or $First -gt 10000 -or $Context -lt 0 -or $Context -gt 20) {throw 'Invalid read limits.'}
foreach ($Relative in @($Request.paths)) {
 $File=ActionFilePath $Request ([string]$Relative)
 $Handle=OpenWorkflowFile $File ([IO.FileMode]::Open) ([IO.FileAccess]::Read) ([IO.FileShare]::ReadWrite) ([string]$Relative) -RootName ([string](Field $Request 'root' 'project'))
 try {
  if ($Handle.Length -gt 4MB) {throw 'Read exceeds 4 MiB.'}
  $Memory=[IO.MemoryStream]::new()
  try {$Handle.CopyTo($Memory);$Bytes=$Memory.ToArray()} finally {$Memory.Dispose()}
 } finally {$Handle.Dispose()}
 $EncodingName=[string](Field $Request 'encoding' '')
 if ($EncodingName) {$Text=(TextEncoding $EncodingName).GetString($Bytes)}
 else {
  $Offset=0
  if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) {$Offset=3}
  try {$Text=$Utf8.GetString($Bytes,$Offset,$Bytes.Length-$Offset)}
  catch [Text.DecoderFallbackException] {$Text=(TextEncoding 'Windows1251').GetString($Bytes)}
 }
 $Lines=$Text -split '\r\n|\n|\r';$Selected=[Collections.Generic.SortedSet[int]]::new()
 if ($Pattern) {
  $Regex=[regex]::new($Pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase,[TimeSpan]::FromSeconds(2))
  for ($I=0;$I -lt $Lines.Count;$I++) {if ($Regex.IsMatch($Lines[$I])) {for ($J=[Math]::Max(0,$I-$Context);$J -le [Math]::Min($Lines.Count-1,$I+$Context);$J++) {[void]$Selected.Add($J)}}}
 } else {for ($I=$Skip;$I -lt [Math]::Min($Lines.Count,$Skip+$First);$I++) {[void]$Selected.Add($I)}}
 Write-Output ('===== '+$Relative+' =====')
 $Selected|Select-Object -First $First|ForEach-Object {'{0,5}: {1}' -f ($_+1),$Lines[$_]}
}
