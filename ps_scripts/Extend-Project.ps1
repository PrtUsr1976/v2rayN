param($Request)
. (Join-Path $PSScriptRoot 'Get-ProjectLayout.ps1')
$Layout=Get-ProjectLayout
$Tools=LocalTools
$Locator=Field $Tools 'project_skill'
if ($null -eq $Locator) { throw 'Configure project_skill in toolchains.local.json.' }
if (Field $Locator 'environment' '') {
  if ($Locator.environment -ne 'CODEX_HOME' -or -not $env:CODEX_HOME) { throw 'CODEX_HOME resource is unavailable.' }
  $SkillRoot=[IO.Path]::GetFullPath((Join-Path $env:CODEX_HOME ([string]$Locator.relative)))
  if (-not $SkillRoot.StartsWith([IO.Path]::GetFullPath($env:CODEX_HOME).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Resource escapes CODEX_HOME.' }
} else {
  $Location=[string]$Locator.path
  $SkillRoot=if ([IO.Path]::IsPathRooted($Location)) { [IO.Path]::GetFullPath($Location) } else { ProjectPath $Location }
}
$Library=[IO.File]::ReadAllText((Join-Path $SkillRoot 'assets/SCRIPT_LIBRARY.json'),$Utf8)|ConvertFrom-Json
$Selected=@(Field $Request 'scripts' @());$Directories=@(Field $Request 'directories' @());$SkillNames=@(Field $Request 'skills' @())
$NewPaths=Field $Request 'paths'
if (-not ($Selected.Count+$Directories.Count+$SkillNames.Count) -and $null -eq $NewPaths) { throw 'Select scripts, skills, directories or paths.' }
$Pending=[Collections.Generic.Stack[string]]::new()
foreach ($Name in $Selected) { $Pending.Push([string]$Name) }
$Seen=@{};$Copies=@();$Dynamic=@()
while ($Pending.Count) {
  $Name=$Pending.Pop()
  if ($Seen.ContainsKey($Name)) { continue };$Seen[$Name]=$true
  $Entry=@($Library.files|Where-Object name -ceq $Name)
  if ($Entry.Count -ne 1 -or $Name -notmatch '^[A-Za-z0-9_-]+\.(ps1|txt)$') { throw ('Unknown library script: '+$Name) }
  $Entry=$Entry[0]
  foreach ($Dependency in @($Entry.requires)) { $Pending.Push([string]$Dependency) }
  if (@($Entry.dynamic_dependencies).Count) { $Dynamic+=@{script=$Name;review=@($Entry.dynamic_dependencies)} }
  $Source=[IO.Path]::GetFullPath((Join-Path $SkillRoot ([string]$Entry.source)))
  if (-not $Source.StartsWith($SkillRoot.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Library source escapes skill.' }
  for ($Scan=$Source;$Scan.Length -ge $SkillRoot.Length;$Scan=Split-Path -Parent $Scan) {
    if ((Get-Item -LiteralPath $Scan -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in script library.' }
    if ($Scan -ieq $SkillRoot) { break }
  }
  if ((Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash -cne $Entry.sha256) { throw 'Library checksum mismatch.' }
  $Relative='ps_scripts/'+$Name;$Target=ProjectPath $Relative
  if (-not (Test-Path -LiteralPath $Target)) { $Copies+=@{source=$Source;relative=$Relative;target=$Target;source_copy=$false;overwrite=$false;sha256=[string]$Entry.sha256} }
}
foreach ($Directory in $Directories) {
  if ([string]$Directory -notmatch '^project_items/[^/]+/.+') { throw 'Technology directories must be inside a project_items component.' }
  [void](ProjectPath ([string]$Directory))
}
if ($null -ne $NewPaths) {
  foreach ($Property in $NewPaths.PSObject.Properties) {
    if ($Property.Name -notmatch '^[A-Za-z][A-Za-z0-9_]{0,63}$' -or $Property.Name -in @('temp_dir','rules','working_data','workflow_state','migrations','component_data','requirements','docs','project_skill')) { throw 'Choose an additional component path key.' }
    [void](ProjectPath ([string]$Property.Value))
    if ([string]$Property.Value -notmatch '^project_items/') { throw 'Additional paths must be inside project_items.' }
    $Current=Field $Layout.paths $Property.Name
    if ($null -ne $Current -and [string]$Current -cne [string]$Property.Value) { throw 'Existing path differs; edit it explicitly.' }
  }
}
$Operation=[string](Field $Request 'operation' 'Extend')
if ($Operation -notin @('Extend','UpdateSkills')) { throw 'operation must be Extend or UpdateSkills.' }
$PlanOnly=Field $Request 'plan_only' $false
$OverwriteLocal=Field $Request 'overwrite_local_changes' $false
if ($PlanOnly -isnot [bool] -or $OverwriteLocal -isnot [bool]) { throw 'plan_only and overwrite_local_changes must be Boolean.' }
if ($Operation -eq 'UpdateSkills' -and ($Selected.Count -or $Directories.Count -or $null -ne $NewPaths -or -not $SkillNames.Count)) { throw 'UpdateSkills is a separate operation accepting only skills and package state preimages.' }
if ($Operation -ne 'UpdateSkills' -and ($OverwriteLocal -or $null -ne (Field $Request 'expected_package_state'))) { throw 'Package update parameters require operation=UpdateSkills.' }
$ImportPath='external_tools/IMPORTS.json'
$ImportFile=ProjectPath $ImportPath
$Record=if (Test-Path -LiteralPath $ImportFile) { [IO.File]::ReadAllText($ImportFile,$Utf8)|ConvertFrom-Json } else { [pscustomobject]@{schema_version=1;skills=@()} }
if ($Record.schema_version -ne 1) { throw 'Invalid import manifest schema.' }
$ImportHash=if (Test-Path -LiteralPath $ImportFile) { (Get-FileHash -LiteralPath $ImportFile).Hash } else { 'missing' }
$ImportNames=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($Entry in @($Record.skills)) { if (-not $ImportNames.Add([string]$Entry.name)) { throw 'Duplicate package in import manifest.' } }
function PackagePath([string]$Base,[string]$Suffix) {
  if (-not $Suffix -or $Suffix -match '(^|[\\/])(\.|\.\.|\.git)([\\/]|$)|[\\:*?\x00-\x1f]' -or $Suffix.StartsWith('/') -or $Suffix -match '(^|/)[^/]*[. ](/|$)') { throw 'Exact package-relative member required.' }
  $Full=[IO.Path]::GetFullPath((Join-Path $Base $Suffix))
  if (-not $Full.StartsWith($Base.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Package member escapes root.' }
  if ([IO.Path]::GetRelativePath($Base,$Full).Replace('\','/') -cne $Suffix) { throw 'Non-canonical package member.' }
  for ($Scan=$Full;$Scan.Length -ge $Base.Length;$Scan=Split-Path -Parent $Scan) {
    if ((Test-Path -LiteralPath $Scan) -and ((Get-Item -LiteralPath $Scan -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Reparse point in package.' }
    if ($Scan -ieq $Base) { break }
  }
  return $Full
}
function PackageSnapshot([string]$Base) {
  $Files=[Collections.Generic.List[object]]::new()
  $Walk=[Collections.Generic.Stack[string]]::new();$Walk.Push($Base)
  while ($Walk.Count) {
    $Directory=$Walk.Pop()
    if ((Get-Item -LiteralPath $Directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in package.' }
    foreach ($Item in Get-ChildItem -LiteralPath $Directory -Force) {
      $Suffix=$Item.FullName.Substring($Base.Length+1).Replace('\','/')
      if ($Item.PSIsContainer -and ($Item.Name -in @('.git','__pycache__') -or ($Item.Name -eq 'temp_fldr' -and -not (TemplateTempAssetPath $Suffix)))) { continue }
      [void](PackagePath $Base $Suffix)
      if ($Item.PSIsContainer) { $Walk.Push($Item.FullName) }
      else { $Files.Add([pscustomobject]@{path=$Suffix;bytes=$Item.Length;sha256=(Get-FileHash -LiteralPath $Item.FullName).Hash}) }
    }
  }
  return @($Files.ToArray()|Sort-Object path)
}
function PackageStateHash($Value) {
  $Hasher=[Security.Cryptography.SHA256]::Create()
  try { return [Convert]::ToHexString($Hasher.ComputeHash($Utf8.GetBytes(($Value|ConvertTo-Json -Compress -Depth 14)))) }
  finally { $Hasher.Dispose() }
}
function VerifyPackageRelease([string]$Base,$Files) {
  $ManifestMember=@($Files|Where-Object path -ceq 'PACKAGE_MANIFEST.json')
  if (-not $ManifestMember.Count) { return }
  $Release=[IO.File]::ReadAllText((PackagePath $Base 'PACKAGE_MANIFEST.json'),$Utf8)|ConvertFrom-Json
  if ($null -eq (Field $Release 'files')) { throw 'Package release manifest has no files.' }
  $Map=@{};foreach ($Entry in $Files) { $Map[$Entry.path]=$Entry }
  $Declared=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($Entry in @($Release.files)) {
    $Member=[string]$Entry.path;[void](PackagePath $Base $Member)
    if ($Member -ieq 'PACKAGE_MANIFEST.json' -or -not $Declared.Add($Member) -or [string]$Entry.sha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'Invalid package release manifest member.' }
    if (-not $Map.ContainsKey($Member) -or $Map[$Member].sha256 -ine $Entry.sha256 -or $Map[$Member].bytes -ne $Entry.bytes) { throw ('Package release manifest mismatch: '+$Member) }
  }
  if ((Field $Release 'format' '') -eq 'new-project-skill-package' -and $Declared.Count+1 -ne $Files.Count) { throw 'Undeclared file in package release.' }
}
$Imports=@();$PackagePlans=@();$Checks=@();$Retired=@();$RetiredHashes=@{};$Backups=@()
if ($SkillNames.Count) {
  $Catalog=[string](Field $Tools 'external_tools_root' '')
  if (-not [IO.Path]::IsPathRooted($Catalog) -or -not (Test-Path -LiteralPath $Catalog -PathType Container)) { throw 'Configure exact external_tools_root.' }
  $Catalog=[IO.Path]::GetFullPath($Catalog).TrimEnd('\','/')
  $SelectedNames=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($Name in $SkillNames) {
    if ([string]$Name -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$' -or -not $SelectedNames.Add([string]$Name)) { throw 'Unique exact catalog package names required.' }
    $Source=PackagePath $Catalog ([string]$Name)
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) { throw ('Missing catalog package: '+$Name) }
    $Relative='external_tools/'+$Name;$Target=ProjectPath $Relative
    if ((Test-Path -LiteralPath $Target) -and -not (Test-Path -LiteralPath $Target -PathType Container)) { throw ('Package destination is not a directory: '+$Name) }
    $SourceFiles=@(PackageSnapshot $Source)
    if (-not $SourceFiles.Count) { throw ('Empty catalog package: '+$Name) }
    VerifyPackageRelease $Source $SourceFiles
    $Existing=Test-Path -LiteralPath $Target -PathType Container
    $Actual=@(if ($Existing) { PackageSnapshot $Target })
    $Previous=@($Record.skills|Where-Object { $_.name -ieq $Name })
    if ($Previous.Count -and $Previous[0].destination -cne $Relative) { throw 'Import manifest destination differs.' }
    $Baseline=@(if ($Previous.Count) { $Previous[0].files })
    $KnownBaseline=($Previous.Count -gt 0 -and $Baseline.Count -gt 0)
    $Expected=@{}
    foreach ($Entry in $Baseline) {
      [void](PackagePath $Target ([string]$Entry.path))
      if ($Expected.ContainsKey([string]$Entry.path) -or [string]$Entry.source_sha256 -notmatch '^[a-fA-F0-9]{64}$' -or [long]$Entry.bytes -lt 0) { throw 'Invalid or duplicate imported member.' }
      $Expected[[string]$Entry.path]=$Entry
    }
    $ActualMap=@{};foreach ($Entry in $Actual) { $ActualMap[$Entry.path]=$Entry }
    $SourceMap=@{};foreach ($Entry in $SourceFiles) { $SourceMap[$Entry.path]=$Entry }
    $Missing=@();$Modified=@();$Added=@();$SourceChanged=@()
    foreach ($Entry in $Baseline) {
      if (-not $ActualMap.ContainsKey($Entry.path)) { $Missing+=$Entry.path }
      elseif ($ActualMap[$Entry.path].sha256 -ine $Entry.source_sha256 -or $ActualMap[$Entry.path].bytes -ne $Entry.bytes) { $Modified+=$Entry.path }
      if (-not $SourceMap.ContainsKey($Entry.path) -or $SourceMap[$Entry.path].sha256 -ine $Entry.source_sha256) { $SourceChanged+=$Entry.path }
    }
    foreach ($Entry in $Actual) { if (-not $Expected.ContainsKey($Entry.path)) { $Added+=$Entry.path } }
    foreach ($Entry in $SourceFiles) { if (-not $Expected.ContainsKey($Entry.path)) { $SourceChanged+=$Entry.path } }
    if ($Existing -and -not $KnownBaseline) {
      $Missing=@($SourceFiles|Where-Object { -not $ActualMap.ContainsKey($_.path) }|ForEach-Object path)
      $Modified=@($SourceFiles|Where-Object { $ActualMap.ContainsKey($_.path) -and $ActualMap[$_.path].sha256 -ine $_.sha256 }|ForEach-Object path)
    }
    $Status=if (-not $Existing) { 'new' } elseif (-not $KnownBaseline) { 'unregistered' } elseif ($Missing.Count -or $Modified.Count -or $Added.Count) { 'needs_review' } elseif ($SourceChanged.Count) { 'source_changed' } else { 'verified' }
    $State=PackageStateHash ([ordered]@{name=[string]$Name;imports_sha256=$ImportHash;actual=$Actual;source=$SourceFiles})
    $Audit=[ordered]@{name=[string]$Name;destination=$Relative;status=$Status;baseline=$(if($KnownBaseline){'IMPORTS.json'}else{'unavailable'});local_changes_verified=$KnownBaseline;expected_files=$Baseline.Count;present_files=$Actual.Count;missing_files=$Missing;modified_files=$Modified;added_files=$Added;source_changed_files=$SourceChanged;state_sha256=$State}
    $Checks+=@($Audit)
    $PackagePlans+=@{name=[string]$Name;source=$Source;target=$Target;relative=$Relative;files=$SourceFiles;actual=$Actual;baseline=$Baseline;existing=$Existing;audit=$Audit}
  }
}
$Summary=[ordered]@{operation=$Operation;scripts=@($Seen.Keys);directories=$Directories;skills=@();skill_checks=$Checks;package_backups=@();dynamic_dependencies=$Dynamic;actions='Register named actions after reading the reference runner; copying does not enable them.'}
if ($PlanOnly) { $Summary|ConvertTo-Json -Depth 12;return }
foreach ($Plan in $PackagePlans) {
  if ($Operation -eq 'Extend' -and $Plan.existing -and $Plan.audit.status -in @('unregistered','needs_review')) {
    $Summary|ConvertTo-Json -Depth 12
    throw ('Existing package is incomplete, locally changed or unregistered: '+$Plan.name+'. Review skill_checks; use a separate UpdateSkills operation.')
  }
  if ($Operation -eq 'UpdateSkills') {
    if (-not $Plan.existing) { throw 'UpdateSkills requires an existing package; use Extend to import a new package.' }
    if ($Plan.audit.local_changes_verified) {
      $Declared=@($Plan.baseline|ForEach-Object path)
      foreach ($Local in $Plan.actual) {
        if ($Local.path -in $Declared) { continue }
        $Incoming=@($Plan.files|Where-Object { $_.path -ieq $Local.path })
        if ($Incoming.Count -and $Incoming[0].sha256 -ine $Local.sha256) { throw ('New release member conflicts with local addition: '+$Plan.name+'/'+$Local.path+'. Preserve or move it explicitly before updating.') }
      }
    }
    $Preimage=[string](Field (Field $Request 'expected_package_state') $Plan.name '')
    if ($Preimage -notmatch '^[a-fA-F0-9]{64}$' -or $Preimage -cne $Plan.audit.state_sha256) { throw ('Package state changed or preimage missing: '+$Plan.name) }
    if (($Plan.audit.modified_files.Count -or $Plan.audit.status -eq 'unregistered') -and -not $OverwriteLocal) { throw ('Local changes or unknown baseline require explicit overwrite_local_changes after review: '+$Plan.name) }
  }
}
foreach ($Plan in $PackagePlans) {
  if ($Plan.existing -and $Operation -ne 'UpdateSkills') { continue }
  if ($Plan.existing) {
    $Backup=SessionTempPath ('backups/package-update/'+[Guid]::NewGuid().ToString('N')+'/'+$Plan.name)
    foreach ($Entry in $Plan.actual) {
      $Original=PackagePath $Plan.target $Entry.path
      $Reserved=ProjectPath ($Backup+'/files/'+$Entry.path)
      [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Reserved))
      [IO.File]::Copy($Original,$Reserved,$false)
      if ((Get-FileHash -LiteralPath $Reserved).Hash -cne $Entry.sha256) { throw 'Package backup checksum mismatch.' }
    }
    $MetadataBackups=@()
    foreach ($Metadata in @($ImportPath,'TEMPLATE_MANIFEST.json')) {
      $Original=ProjectPath $Metadata
      if (Test-Path -LiteralPath $Original) {
        $BeforeHash=(Get-FileHash -LiteralPath $Original -Algorithm SHA256).Hash
        $BeforeBytes=(Get-Item -LiteralPath $Original).Length
        $Reserved=ProjectPath ($Backup+'/metadata/'+$Metadata)
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Reserved))
        [IO.File]::Copy($Original,$Reserved,$false)
        if ((Get-FileHash -LiteralPath $Reserved -Algorithm SHA256).Hash -cne $BeforeHash -or (Get-Item -LiteralPath $Reserved).Length -ne $BeforeBytes -or (Get-FileHash -LiteralPath $Original -Algorithm SHA256).Hash -cne $BeforeHash -or (Get-Item -LiteralPath $Original).Length -ne $BeforeBytes) {throw 'Metadata backup checksum or preimage mismatch.'}
        $MetadataBackups+=@{path=$Metadata;backup_path=('metadata/'+$Metadata);bytes=$BeforeBytes;sha256=$BeforeHash}
      }
    }
    SaveText ($Backup+'/BACKUP_MANIFEST.json') (([ordered]@{package=$Plan.name;state_sha256=$Plan.audit.state_sha256;files=$Plan.actual;metadata=$MetadataBackups;retains_local_additions=$true})|ConvertTo-Json -Depth 10)
    $Backups+=@{name=$Plan.name;path=$Backup;files=$Plan.actual.Count}
    Write-Output ('PACKAGE_BACKUP '+$Plan.name+' '+$Backup)
    $Current=@{};foreach ($Entry in $Plan.files) { $Current[$Entry.path]=$true }
    foreach ($Entry in $Plan.baseline) {
      if (-not $Current.ContainsKey($Entry.path)) {
        $Relative=$Plan.relative+'/'+$Entry.path;$Retired+=$Relative
        $Before=@($Plan.actual|Where-Object { $_.path -ieq $Entry.path })
        $RetiredHashes[$Relative]=if($Before.Count){$Before[0].sha256}else{'missing'}
      }
    }
  }
  foreach ($Entry in $Plan.files) {
    $Before=@($Plan.actual|Where-Object { $_.path -ieq $Entry.path })
    $TargetHash=if($Before.Count){$Before[0].sha256}else{'missing'}
    $Copies+=@{source=(PackagePath $Plan.source $Entry.path);relative=($Plan.relative+'/'+$Entry.path);target=(ProjectPath ($Plan.relative+'/'+$Entry.path));source_copy=$true;overwrite=[bool]$Plan.existing;sha256=$Entry.sha256;expected_target_sha256=$TargetHash}
  }
  $Imports+=@{name=$Plan.name;source=$Plan.source;destination=$Plan.relative;copied_on=[DateTime]::UtcNow.ToString('yyyy-MM-dd');files=@($Plan.files|ForEach-Object {@{path=$_.path;bytes=$_.bytes;source_sha256=$_.sha256}})}
}
$Summary.skills=@($Imports|ForEach-Object {$_.name});$Summary.package_backups=$Backups
if (-not ($Copies.Count+$Directories.Count+$Imports.Count) -and $null -eq $NewPaths) { $Summary|ConvertTo-Json -Depth 12;return }
foreach ($Directory in $Directories) { [void][IO.Directory]::CreateDirectory((ProjectPath ([string]$Directory))) }
foreach ($Copy in $Copies) {
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Copy.target))
  if ((Get-FileHash -LiteralPath $Copy.source).Hash -cne $Copy.sha256) { throw 'Source changed after package preflight.' }
  if ($Copy.overwrite) {
    if (Test-Path -LiteralPath $Copy.target) {
      if ($Copy.expected_target_sha256 -eq 'missing' -or -not (Test-Path -LiteralPath $Copy.target -PathType Leaf) -or (Get-FileHash -LiteralPath $Copy.target).Hash -cne $Copy.expected_target_sha256) { throw 'Package target changed after backup.' }
    } elseif ($Copy.expected_target_sha256 -ne 'missing') { throw 'Package target disappeared after backup.' }
  }
  [IO.File]::Copy($Copy.source,$Copy.target,[bool]$Copy.overwrite)
  if ((Get-FileHash -LiteralPath $Copy.target).Hash -cne $Copy.sha256) { throw 'Copy changed during import; review applied files.' }
}
if ($null -ne $NewPaths) {
  BackupText 'project-layout.json'
  foreach ($Property in $NewPaths.PSObject.Properties) {
    if ($null -eq (Field $Layout.paths $Property.Name)) { $Layout.paths|Add-Member -NotePropertyName $Property.Name -NotePropertyValue ([string]$Property.Value) }
  }
  SaveText 'project-layout.json' ($Layout|ConvertTo-Json -Depth 12)
}
foreach ($Relative in $Retired) {
  $Target=ProjectPath $Relative
  if (Test-Path -LiteralPath $Target) {
    if ($RetiredHashes[$Relative] -eq 'missing' -or (Get-FileHash -LiteralPath $Target).Hash -cne $RetiredHashes[$Relative]) { throw 'Retired package member changed after backup.' }
    [IO.File]::Delete($Target)
  }
}
if ($Imports.Count) {
  if (Test-Path -LiteralPath $ImportFile) { BackupText $ImportPath }
  foreach ($Import in $Imports) { $Record.skills=@($Record.skills|Where-Object { $_.name -ine $Import.name })+@($Import) }
  SaveText $ImportPath ($Record|ConvertTo-Json -Depth 12)
}
$Manifest=[IO.File]::ReadAllText((ProjectPath 'TEMPLATE_MANIFEST.json'),$Utf8)|ConvertFrom-Json
$Entries=[Collections.Generic.List[object]]::new()
foreach ($Entry in $Manifest.files) { if ($Entry.path -notin $Retired) { $Entries.Add($Entry) } }
foreach ($Copy in $Copies) {
  if (ExcludedProjectFile $Copy.relative) { continue }
  if (@($Entries|Where-Object path -ceq $Copy.relative).Count) { continue }
  $Entry=[ordered]@{path=$Copy.relative;encoding='Utf8';eol='CRLF';bytes=0;sha256='';source_copy=[bool]$Copy.source_copy}
  if ($Copy.source_copy) { $Entry.encoding='Binary';$Entry.eol='Preserve' }
  $Entries.Add([pscustomobject]$Entry)
}
if ($Imports.Count -and -not @($Entries|Where-Object path -eq 'external_tools/IMPORTS.json').Count) { $Entries.Add([pscustomobject]@{path='external_tools/IMPORTS.json';encoding='Utf8';eol='CRLF';bytes=0;sha256=''}) }
BackupText 'TEMPLATE_MANIFEST.json'
$Manifest.files=@($Entries.ToArray())
SaveText 'TEMPLATE_MANIFEST.json' ($Manifest|ConvertTo-Json -Depth 12)
& (Join-Path $PSScriptRoot 'Update-ProjectManifest.ps1') -Request ([pscustomobject]@{mode='Update';add_paths=@();remove_paths=@()})
$Summary|ConvertTo-Json -Depth 12
