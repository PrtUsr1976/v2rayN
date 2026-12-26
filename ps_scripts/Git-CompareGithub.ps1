param($Request)
. (Join-Path $PSScriptRoot 'Git-Common.ps1')
AssertGitRoot
$Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
if ($Layout.git.remote -notmatch '^[A-Za-z][A-Za-z0-9_-]+$' -or $Layout.git.branch -notmatch '^[A-Za-z][A-Za-z0-9._/-]+$') { throw 'Configure remote/branch.' }
$Local=(GitResult @('rev-parse','HEAD')).stdout.Trim()
$Remote=(GitResult @('ls-remote','--heads',$Layout.git.remote,('refs/heads/'+$Layout.git.branch))).stdout.Trim()
if ($Remote -notmatch '^([0-9a-f]{40,64})\s' -or $Matches[1] -ne $Local) { throw ('Remote HEAD differs: '+$Remote) }
Write-Output ('REMOTE_VERIFIED='+$Local)
