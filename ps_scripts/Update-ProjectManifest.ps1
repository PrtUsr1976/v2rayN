param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$ManifestFile=ProjectPath 'TEMPLATE_MANIFEST.json'
$Manifest=[IO.File]::ReadAllText($ManifestFile)|ConvertFrom-Json
$Mode=[string](Field $Request 'mode' 'Verify')
if ($Mode -notin @('Verify','Update')) { throw 'Mode must be Verify or Update.' }
$Add=@(Field $Request 'add_paths' @());$Remove=@(Field $Request 'remove_paths' @())
if ($Mode -eq 'Verify' -and ($Add.Count -or $Remove.Count)) { throw 'Membership changes require Update.' }
$Entries=[Collections.Generic.List[object]]::new()
foreach ($Entry in $Manifest.files) {
  if ($Entry.path -in $Remove) { continue }
  if (LocalDataPath ([string]$Entry.path)) {
    if ($Mode -eq 'Verify') { throw ('Local data must not be in the delivery manifest: '+$Entry.path) }
    continue
  }
  $Entries.Add($Entry)
}
foreach ($Path in $Add) {
  [void](ProjectPath $Path)
  if (@($Entries|Where-Object path -eq $Path).Count) { throw 'Duplicate manifest entry.' }
  if ((ExcludedProjectFile $Path) -and $Path -ne 'temp_fldr/README.md') { throw 'Local-only manifest entry.' }
  $Entries.Add([pscustomobject]@{path=$Path;encoding=[string](Field $Request 'encoding' 'Utf8');eol=[string](Field $Request 'eol' 'CRLF');bytes=0;sha256=''})
}
foreach ($Entry in $Entries) {
  $File=ProjectPath ([string]$Entry.path)
  $Hash=(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash
  if ($Mode -eq 'Verify') { if ($Hash -ne $Entry.sha256 -or (Get-Item -LiteralPath $File).Length -ne $Entry.bytes) { throw ('Manifest mismatch: '+$Entry.path) } }
  else { $Entry.sha256=$Hash;$Entry.bytes=(Get-Item -LiteralPath $File).Length }
}
if ($Mode -eq 'Update') {
  BackupText 'TEMPLATE_MANIFEST.json'
  $Manifest.files=@($Entries.ToArray())
  SaveText 'TEMPLATE_MANIFEST.json' (($Manifest|ConvertTo-Json -Depth 8)+[char]13+[char]10)
}
Write-Output ('MANIFEST_'+$Mode.ToUpperInvariant()+'_OK files='+$Entries.Count)
