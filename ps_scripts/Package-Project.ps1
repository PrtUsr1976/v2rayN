param([string[]]$Paths)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
if (-not $Paths.Count) { throw 'Explicit package paths required.' }
$Output=ProjectPath (SessionTempPath ('scratch/packages/package_'+[DateTime]::UtcNow.ToString('yyyyMMdd_HHmmssfff')+'.zip'))
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $Output))
Add-Type -AssemblyName System.IO.Compression.FileSystem
$Zip=[IO.Compression.ZipFile]::Open($Output,[IO.Compression.ZipArchiveMode]::Create)
$Entries=@();$Seen=@{}
try {
  foreach ($Path in $Paths) {
    foreach ($File in @(ProjectFiles $Path)) {
      $Relative=$File.FullName.Substring($ProjectRoot.Length+1).Replace('\','/')
      if (ExcludedProjectFile $Relative) { throw 'Excluded package content.' }
      if ($Seen.ContainsKey($Relative)) { continue };$Seen[$Relative]=$true
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($Zip,$File.FullName,$Relative)
      $Entries+=[ordered]@{path=$Relative;bytes=$File.Length;sha256=(Get-FileHash -LiteralPath $File.FullName -Algorithm SHA256).Hash}
    }
  }
} finally { $Zip.Dispose() }
$Zip=[IO.Compression.ZipFile]::OpenRead($Output)
try { if ($Zip.Entries.Count -ne $Entries.Count) { throw 'ZIP entry count mismatch.' } } finally { $Zip.Dispose() }
$Sha=(Get-FileHash -LiteralPath $Output -Algorithm SHA256).Hash
SaveText ($Output.Substring($ProjectRoot.Length+1)+'.manifest.json') (([ordered]@{sha256=$Sha;files=$Entries})|ConvertTo-Json -Depth 6)
Write-Output ('PACKAGE '+$Output.Substring($ProjectRoot.Length+1)+' SHA256='+$Sha)

