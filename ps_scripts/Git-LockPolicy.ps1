param([string]$Action,$Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
# Import with Git-Project.ps1 and call only from the trusted Project-LockPolicy.ps1.
if ($Action -notin @('GitStatus','GitDiff','GitInitialize','GitConnect','GitSave','GitAmend','GitPush','GitCompareGithub','GitAuditGithub','GithubInspect')) {
  throw ('Declare a trusted Git resource plan for '+$Action+'; Legacy is not automatic.')
}
$Keys=@('git')
foreach ($Path in @((Field $Request 'paths' @()))+@((Field $Request 'untrack_paths' @()))) { $Keys+=('file|'+(ProjectPath ([string]$Path))) }
if ($Action -in @('GitSave','GitAmend')) { $Keys+=('file|'+(ProjectPath 'TEMPLATE_MANIFEST.json')) }
$Context=@('Git-LockPolicy.ps1','Git-Common.ps1','Git-Project.ps1','Git-Diff.ps1','Git-PreCommitCheck.ps1','Git-Untrack.ps1','Git-CompareGithub.ps1','Git-AuditGithub.ps1','Inspect-GithubRepository.ps1')|ForEach-Object { ProjectPath ('ps_scripts/'+$_) }
return [pscustomobject]@{kind='Resources';keys=$Keys;context_files=@($Context)}
