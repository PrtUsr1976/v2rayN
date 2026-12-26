param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$File=ProjectPath ([string]$Request.path)
if ([IO.Path]::GetExtension($File) -ne '.zip' -or (Get-Item -LiteralPath $File).Length -gt 100MB) { throw 'ZIP input limit exceeded.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$Zip=[IO.Compression.ZipFile]::OpenRead($File)
$Total=0
try {
  if ($Zip.Entries.Count -gt 10000) { throw 'Too many ZIP entries.' }
  foreach ($Entry in $Zip.Entries) {
    if ($Entry.FullName -match '(^|[\\/])\.\.([\\/]|$)|^[\\/]|^[A-Za-z]:') { throw 'Unsafe ZIP entry.' }
    if ($Entry.FullName -notlike [string](Field $Request 'entry_pattern' '*')) { continue }
    Write-Output ($Entry.FullName+' bytes='+$Entry.Length)
    if (-not (Field $Request 'include_content' $false) -or -not $Entry.Name) { continue }
    if ([IO.Path]::GetExtension($Entry.Name) -notin @('.md','.txt','.c','.h','.pas','.xml','.json','.ini','.cfg','.kt','.kts','.gradle','.properties','.ps1')) { continue }
    $Total+=$Entry.Length
    if ($Entry.Length -gt 1MB -or $Total -gt 8MB) { throw 'ZIP text size limit exceeded.' }
    $Stream=$Entry.Open()
    try {
      $Reader=[IO.StreamReader]::new($Stream,(TextEncoding ([string](Field $Request 'encoding' 'Utf8'))),$false)
      try { Write-Output $Reader.ReadToEnd() } finally { $Reader.Dispose() }
    } finally { $Stream.Dispose() }
  }
} finally { $Zip.Dispose() }
