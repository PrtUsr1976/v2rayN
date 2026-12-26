param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Regex=[regex]::new([string]$Request.pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase,[TimeSpan]::FromSeconds(2))
$Masks=@('*.md','*.txt','*.ps1','*.psm1','*.psd1','*.json','*.jsonc','*.c','*.h','*.cpp','*.hpp','*.pas','*.inc','*.kt','*.kts','*.java','*.xml','*.gradle','*.ini','*.cfg','*.py','*.pyi','*.asm','*.s','*.bat','*.cmd','*.yaml','*.yml','*.in','*.sh','*.toml')
$Custom=Field $Request 'text_masks'
if ($null -ne $Custom) { $Masks=@($Custom) }
if ($Masks.Count -lt 1 -or $Masks.Count -gt 128) { throw 'text_masks must contain 1..128 file-name masks.' }
$Matchers=@(foreach ($Mask in $Masks) {
  if ($Mask -isnot [string] -or [string]::IsNullOrWhiteSpace($Mask) -or $Mask.Length -gt 256 -or $Mask -match '[\\/:\x00-\x1f]') { throw 'text_masks accepts file-name masks, without directories.' }
  [Management.Automation.WildcardPattern]::new($Mask,[Management.Automation.WildcardOptions]::IgnoreCase)
})
$EncodingName=[string](Field $Request 'encoding' '')
if ($EncodingName) { $null=TextEncoding $EncodingName }
$Diagnostic=@{excluded_files=0;excluded_directories=[Collections.Generic.List[object]]::new()}
$Reasons=[ordered]@{project_policy=0;text_mask=0;size_limit=0;binary=0;match_limit=0;read_or_decode_error=0}
$Queue=[Collections.Generic.List[object]]::new()
$Count=0;$Scanned=0;$FullScanned=0;$Visited=0;$Enumerated=0;$LimitReached=$false;$Partial=$false;$EnumerationComplete=$false;$Failed=$false
try {
  $Files=@(ProjectFiles ([string](Field $Request 'path' '.')) $Diagnostic)
  $EnumerationComplete=$true
  $Enumerated=$Files.Count+$Diagnostic.excluded_files
  $Reasons.project_policy=$Diagnostic.excluded_files
  foreach ($File in $Files) {
    $Selected=$false
    foreach ($Matcher in $Matchers) { if ($Matcher.IsMatch($File.Name)) { $Selected=$true;break } }
    if (-not $Selected) { $Reasons.text_mask++;continue }
    if ($File.Length -gt 1MB) { $Reasons.size_limit++;continue }
    $Queue.Add($File)
  }
  foreach ($File in $Queue) {
    $Visited++
    try {
      $Bytes=[IO.File]::ReadAllBytes($File.FullName)
      if ($Bytes -contains [byte]0) { $Reasons.binary++;continue }
      if ($EncodingName) { $Text=(TextEncoding $EncodingName).GetString($Bytes) }
      else {
        $Offset=0
        if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) { $Offset=3 }
        try { $Text=$Utf8.GetString($Bytes,$Offset,$Bytes.Length-$Offset) }
        catch [Text.DecoderFallbackException] { $Text=(TextEncoding 'Windows1251').GetString($Bytes) }
      }
    } catch {
      $Reasons.read_or_decode_error++
      throw ('Cannot decode/search file '+$File.FullName.Substring($ProjectRoot.Length+1)+': '+$_.Exception.Message)
    }
    $Scanned++
    $Lines=$Text -split '\r\n|\n|\r'
    for ($I=0;$I -lt $Lines.Count;$I++) {
      if ($Regex.IsMatch($Lines[$I])) {
        Write-Output ($File.FullName.Substring($ProjectRoot.Length+1)+':'+($I+1)+': '+$Lines[$I])
        $Count++
        if ($Count -ge 1000) { $LimitReached=$true;$Partial=($I -lt $Lines.Count-1);break }
      }
    }
    if (-not $Partial) { $FullScanned++ }
    if ($LimitReached) { break }
  }
} catch { $Failed=$true;throw }
finally {
  $Pending=$Queue.Count-$Visited
  if ($LimitReached) { $Reasons.match_limit=$Pending }
  $Skipped=0;foreach ($Value in $Reasons.Values) { $Skipped+=[int]$Value }
  $Summary=[ordered]@{
    enumerated_files=$Enumerated;scanned_files=$Scanned;fully_scanned_files=$FullScanned;skipped_files=$Skipped
    skipped_by_reason=$Reasons;unvisited_files=$Pending;partially_scanned_files=[int]$Partial
    matches=$Count;match_limit=1000;limit_reached=$LimitReached
    scan_complete=($EnumerationComplete -and -not $Failed -and $Pending -eq 0 -and -not $Partial)
    enumeration_complete=$EnumerationComplete;failed=$Failed;text_masks=$Masks;max_file_bytes=1048576
    excluded_directory_count=$Diagnostic.excluded_directories.Count
    excluded_directories=@($Diagnostic.excluded_directories|Select-Object -First 100)
    excluded_directory_list_truncated=($Diagnostic.excluded_directories.Count -gt 100)
    excluded_directory_file_counts='not_enumerated'
  }
  Write-Output ('FIND_TEXT_SUMMARY '+($Summary|ConvertTo-Json -Compress -Depth 8))
}
