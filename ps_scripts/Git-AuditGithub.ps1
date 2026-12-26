param($Request)
. (Join-Path $PSScriptRoot 'Git-Common.ps1')
# No fetch, index refresh, config writes or arbitrary Git arguments.
foreach ($Name in $Request.PSObject.Properties.Name) {
  if ($Name -notin @('id','chat_id','action')) { throw 'GitAuditGithub accepts only id, chat_id and action.' }
}
function AuditGit([string[]]$Arguments) {
  try {
    $Result=GitResult (@('--no-optional-locks')+$Arguments) -RawStdout
    return $Utf8.GetString($Result.stdout_bytes)
  } catch { throw 'Read-only Git audit failed; the audit is incomplete.' }
}
$Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'),$Utf8)|ConvertFrom-Json
$Remote=[string]$Layout.git.remote;$Branch=[string]$Layout.git.branch;$Url=[string]$Layout.git.url
if ($Remote -notmatch '^[A-Za-z][A-Za-z0-9_-]+$' -or $Branch -notmatch '^[A-Za-z0-9][A-Za-z0-9._/-]*$' -or $Branch.Contains('..') -or $Url -notmatch '^https://github[.]com/[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+$') { throw 'Configure the GitHub HTTPS URL, remote and branch in project-layout.json.' }
$Started=[DateTime]::UtcNow.ToString('o')
$Top=(AuditGit @('rev-parse','--show-toplevel')).Trim()
if ([IO.Path]::GetFullPath($Top) -ine $ProjectRoot) { throw 'Unexpected Git root.' }
if ((AuditGit @('config','--get',('remote.'+$Remote+'.url'))).Trim() -cne $Url) { throw 'Configured remote differs from project-layout.json.' }
$Head=(AuditGit @('rev-parse','HEAD')).Trim()
$Current=(AuditGit @('branch','--show-current')).Trim()
$Index=AuditGit @('ls-files','--stage','-z')
$StatusArgs=@('-c','status.renames=false','status','--porcelain=v1','-z','--untracked-files=all','--ignore-submodules=none')
$Status=AuditGit $StatusArgs
$Working=@();$Staged=@();$Untracked=@();$ExcludedUntracked=0;$Conflicts=@()
foreach ($Record in $Status.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)) {
  if ($Record -notmatch '^([ MTADRCU?!]{2}) ([\s\S]+)$') { throw 'Unexpected Git status record.' }
  $Code=$Matches[1];$Path=$Matches[2]
  if ($Code -eq '??') {
    if (GitFileAllowed $Path) { $Untracked+=$Path } else { $ExcludedUntracked++ }
    continue
  }
  if ($Code.Contains('U') -or $Code -in @('AA','DD')) { $Conflicts+=$Path }
  if ($Code[0] -ne [char]' ') { $Staged+=$Path }
  if ($Code[1] -ne [char]' ') { $Working+=$Path }
}
$Live=(AuditGit @('ls-remote','--exit-code',$Url,('refs/heads/'+$Branch))).Trim()
if ($Live -notmatch '^([0-9a-f]{40,64})\s+refs/heads/[^\s]+$') { throw 'Configured branch was not returned by live GitHub ls-remote.' }
$RemoteHead=$Matches[1]
if ($Head -cne (AuditGit @('rev-parse','HEAD')).Trim() -or $Index -cne (AuditGit @('ls-files','--stage','-z')) -or $Status -cne (AuditGit $StatusArgs)) { throw 'Local Git state changed during the audit; repeat the read-only request.' }
$Clean=($Working.Count -eq 0 -and $Staged.Count -eq 0 -and $Conflicts.Count -eq 0)
$Equal=($Head -ceq $RemoteHead)
$BranchMatches=($Current -ceq $Branch)
$Report=[ordered]@{
  schema_version=1;repository=$Url;remote=$Remote;configured_branch=$Branch;current_branch=$Current;branch_matches=$BranchMatches
  head=$Head;github_branch_head=$RemoteHead;head_equals_github_branch=$Equal
  tracked_files_saved_in_git=$Clean;relevant_untracked_files=$Untracked.Count
  all_saved_to_github=($Clean -and $Untracked.Count -eq 0 -and $Equal -and $BranchMatches)
  working_changes=$Working;staged_changes=$Staged;untracked_files=$Untracked;conflicts=$Conflicts;excluded_untracked_files=$ExcludedUntracked
  remote_source='live git ls-remote; no fetch';started_utc=$Started;finished_utc=[DateTime]::UtcNow.ToString('o')
}
Write-Output ($Report|ConvertTo-Json -Depth 6 -Compress)
