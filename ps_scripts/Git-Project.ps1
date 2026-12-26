param([ValidateSet('Status','Diff','Save','Push','Initialize','Connect','Amend')][string]$Mode,$Request)
. (Join-Path $PSScriptRoot 'Git-Common.ps1')
$Paths=@(GitPaths $Request)
if ($Mode -eq 'Initialize') {
  if (Test-Path -LiteralPath (Join-Path $ProjectRoot '.git')) { throw 'Repository already exists.' }
  $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
  if ($Layout.git.branch -notmatch '^[A-Za-z][A-Za-z0-9._/-]+$') { throw 'Configure initial branch.' }
  Write-Output (GitResult @('init',('--initial-branch='+$Layout.git.branch))).stdout
  if (Field $Request 'user_name' '') { Write-Output (GitResult @('config','--local','user.name',[string]$Request.user_name)).stdout }
  if (Field $Request 'user_email' '') { Write-Output (GitResult @('config','--local','user.email',[string]$Request.user_email)).stdout }
  return
}
AssertGitRoot
switch ($Mode) {
  'Connect' {
    $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
    if ($Layout.git.remote -notmatch '^[A-Za-z][A-Za-z0-9_-]+$' -or $Layout.git.url -notmatch '^https://[^/\s]+/[^/\s]+/[^/\s]+(\.git)?$') { throw 'Configure remote name/HTTPS URL.' }
    $Existing=GitResult @('remote','get-url',$Layout.git.remote) @(0,2,128)
    if ($Existing.code -eq 0 -and $Existing.stdout.Trim() -ne $Layout.git.url) { throw 'Existing remote differs.' }
    if ($Existing.code -ne 0) { Write-Output (GitResult @('remote','add',$Layout.git.remote,$Layout.git.url)).stdout }
  }
  'Status' {
    Write-Output (GitResult @('status','--short','--branch','--untracked-files=all')).stdout
    if (Field $Request 'tracked_local_data' $false) {
      foreach ($Path in (GitResult @('ls-files','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)) {
        if (LocalDataPath $Path) {
          $Full=ProjectPath $Path
          [ordered]@{tracked_local_data=$true;path=$Path;bytes=(Get-Item -LiteralPath $Full).Length;sha256=(Get-FileHash -LiteralPath $Full).Hash}|ConvertTo-Json -Compress
        }
      }
    }
  }
  'Diff' { & (Join-Path $PSScriptRoot 'Git-Diff.ps1') -Request $Request -Paths $Paths }
  'Save' {
    $Untrack=@(Field $Request 'untrack_paths' @())
    if ((-not $Paths.Count -and -not $Untrack.Count) -or -not (Field $Request 'message' '')) { throw 'Explicit source paths or untrack_paths and message required.' }
    foreach ($Path in $Untrack) {
      [void](ProjectPath ([string]$Path))
      if (-not (LocalDataPath ([string]$Path))) { throw 'untrack_paths must name excluded local data.' }
    }
    $Selected=@($Paths)+@($Untrack)
    $Staged=(GitResult @('diff','--cached','--name-only','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    if (@($Staged|Where-Object { $_ -notin $Selected }).Count) { throw 'Other staged changes exist; refusing mixed commit.' }
    if ($Untrack.Count) { & (Join-Path $PSScriptRoot 'Git-Untrack.ps1') -Request ([pscustomobject]@{paths=$Untrack;allowed_staged_paths=$Paths}) }
    GitStagePaths $Paths
    & (Join-Path $PSScriptRoot 'Git-PreCommitCheck.ps1') -Request $Request
    $MessageFile=SessionTempPath ('git/commit-message-'+[Guid]::NewGuid().ToString('N')+'.txt')
    SaveText $MessageFile ([string]$Request.message) 'Utf8' 'LF'
    Write-Output (GitResult @('commit','--file',(ProjectPath $MessageFile))).stdout
  }
  'Amend' {
    # Заменяет только проверенную вершину и выбранные файлы; публикация включается явно.
    $Expected=[string](Field $Request 'expected_head' '')
    $Publish=Field $Request 'publish' $false
    if (-not $Paths.Count -or $Expected -notmatch '^[0-9a-f]{40}([0-9a-f]{24})?$' -or $Publish -isnot [bool]) { throw 'Explicit paths, reviewed expected_head and boolean publish required.' }
    $Paths=@($Paths|ForEach-Object { (ProjectPath $_).Substring($ProjectRoot.Length+1).Replace('\','/') }|Sort-Object -Unique)
    $Old=(GitResult @('rev-parse','HEAD')).stdout.Trim()
    if ($Old -ne $Expected) { throw 'HEAD differs from reviewed expected_head.' }
    $RemoteExpected=[string](Field $Request 'expected_remote_head' '')
    if ($Publish) {
      if ($RemoteExpected -ne $Expected) { throw 'Published amend requires the same reviewed expected_remote_head and expected_head.' }
      $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
      if ($Layout.git.remote -notmatch '^[A-Za-z][A-Za-z0-9_-]+$' -or $Layout.git.branch -notmatch '^[A-Za-z][A-Za-z0-9._/-]+$' -or $Layout.git.url -notmatch '^https://[^/\s]+/[^/\s]+/[^/\s]+(\.git)?$') { throw 'Configure remote, branch and HTTPS URL.' }
      $Branch=(GitResult @('branch','--show-current')).stdout.Trim()
      if ($Branch -ne $Layout.git.branch) { throw 'Current branch differs from profile.' }
      $ConfiguredUrl=(GitResult @('config','--get',('remote.'+$Layout.git.remote+'.url'))).stdout.Trim()
      if ($ConfiguredUrl -ne $Layout.git.url) { throw 'Remote URL differs from profile.' }
      Write-Output (GitResult @('fetch','--no-tags',$Layout.git.remote,('refs/heads/'+$Branch+':refs/remotes/'+$Layout.git.remote+'/'+$Branch))).stdout
      $RemoteHead=(GitResult @('rev-parse',('refs/remotes/'+$Layout.git.remote+'/'+$Branch))).stdout.Trim()
      if ($RemoteHead -ne $RemoteExpected) { throw 'Remote HEAD differs from reviewed expected_remote_head.' }
    } elseif ((GitResult @('branch','-r','--contains',$Old)).stdout.Trim()) {
      throw 'HEAD is present in remote-tracking refs; review published amend with publish=true.'
    }
    $Staged=(GitResult @('diff','--cached','--name-only','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    if (@($Staged|Where-Object { $_ -notin $Paths }).Count) { throw 'Other staged changes exist; refusing mixed amend.' }
    & (Join-Path $PSScriptRoot 'Git-Diff.ps1') -Request ([pscustomobject]@{cached=$false}) -Paths $Paths -CheckWhitespace
    GitStagePaths $Paths
    & (Join-Path $PSScriptRoot 'Git-PreCommitCheck.ps1') -Request $Request
    if ((GitResult @('diff','--cached','--quiet') @(0,1)).code -ne 1) { throw 'No selected changes to amend.' }
    $Tree=(GitResult @('write-tree')).stdout.Trim()
    $Parents=(GitResult @('show','-s','--format=%P','HEAD')).stdout.Trim()
    $Message=(GitResult @('show','-s','--format=%B','HEAD')).stdout
    $Count=(GitResult @('rev-list','--count','HEAD')).stdout.Trim()
    $Backup='refs/backup/before-amend-'+$Old
    $Found=GitResult @('show-ref','--verify','--quiet',$Backup) @(0,1)
    if ($Found.code -eq 1) { Write-Output (GitResult @('update-ref',$Backup,$Old,('0'*$Old.Length))).stdout }
    elseif ((GitResult @('rev-parse',$Backup)).stdout.Trim() -ne $Old) { throw 'Backup ref differs from previous HEAD.' }
    Write-Output (GitResult @('commit','--amend','--no-edit')).stdout
    $New=(GitResult @('rev-parse','HEAD')).stdout.Trim()
    if ((GitResult @('rev-parse','HEAD^{tree}')).stdout.Trim() -ne $Tree -or (GitResult @('show','-s','--format=%P','HEAD')).stdout.Trim() -ne $Parents -or (GitResult @('show','-s','--format=%B','HEAD')).stdout -ne $Message -or (GitResult @('rev-list','--count','HEAD')).stdout.Trim() -ne $Count) { throw 'Amend changed the reviewed tree, message or ancestry.' }
    $Result=[ordered]@{old_commit=$Old;new_commit=$New;backup_ref=$Backup;commit_count=[int]$Count;publication_verified=$false}
    SaveText (WorkflowPath 'git/amend-result.json') ($Result|ConvertTo-Json)
    if ($Publish) {
      $Lease='--force-with-lease=refs/heads/'+$Branch+':'+$RemoteExpected
      Write-Output (GitResult @('push',$Lease,$Layout.git.remote,('HEAD:refs/heads/'+$Branch))).stdout
      & (Join-Path $PSScriptRoot 'Git-CompareGithub.ps1') -Request $Request
      $Result.publication_verified=$true
      SaveText (WorkflowPath 'git/amend-result.json') ($Result|ConvertTo-Json)
    }
    Write-Output ('AMEND_OK OLD='+$Old+' NEW='+$New+' BACKUP='+$Backup+' PUBLICATION_VERIFIED='+$Result.publication_verified)
  }
  'Push' {
    $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
    if ($Layout.git.remote -notmatch '^[A-Za-z][A-Za-z0-9_-]+$' -or $Layout.git.branch -notmatch '^[A-Za-z][A-Za-z0-9._/-]+$') { throw 'Configure remote/branch.' }
    $Branch=(GitResult @('branch','--show-current')).stdout.Trim()
    if ($Branch -ne $Layout.git.branch) { throw 'Current branch differs from profile.' }
    Write-Output (GitResult @('push',$Layout.git.remote,('HEAD:refs/heads/'+$Branch))).stdout
    & (Join-Path $PSScriptRoot 'Git-CompareGithub.ps1') -Request $Request
  }
}
