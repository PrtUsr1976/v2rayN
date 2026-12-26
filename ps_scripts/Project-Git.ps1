. (Join-Path $PSScriptRoot 'Git-Common.ps1')
function AssertProjectGitPaths($Request) {
    foreach ($Relative in @(Field $Request 'paths' @())) {
        $Full = ProjectPath ([string]$Relative)
        $Name = [IO.Path]::GetRelativePath($ProjectRoot,$Full).Replace('\','/')
        if ((Test-Path -LiteralPath $Full -PathType Container) -or $Name -match '(^|/)(hwid|subs_links|subscription_configs|downloaded_subscriptions|guiConfigs|guiLogs|binLogs|obj)(/|$)|^ps_scripts/(edit_operations|git_task|workflow_migration)\.json$' -or (ExcludedProjectFile $Name)) { throw 'Only explicit source/document files may be staged; private and generated paths are blocked.' }
    }
}
function AssertProjectGitIdentity([switch]$Configure,[switch]$CheckHead) {
    AssertGitRoot
    $Expected = '256751995+PrtUsr1976@users.noreply.github.com'
    if ($Configure) { $null = GitResult @('config','--local','user.email',$Expected) }
    foreach ($Name in @('GIT_AUTHOR_IDENT','GIT_COMMITTER_IDENT')) {
        $Value = (GitResult @('var',$Name)).stdout.Trim()
        if ($Value -notmatch '<([^>]+)>') { throw 'Cannot determine effective Git identity.' }
        if ($Matches[1] -ine $Expected) { throw 'Effective Git author/committer must use the confirmed GitHub noreply; inspect environment overrides.' }
    }
    if ($CheckHead) {
        foreach ($Email in (GitResult @('show','-s','--format=%ae%n%ce','HEAD')).stdout.Trim().Split([char]10)) {
            if ($Email.Trim() -ine $Expected) { throw 'HEAD author/committer differs from the confirmed GitHub noreply. Do not rewrite history without a separate instruction.' }
        }
    }
    Write-Output 'GIT_IDENTITY_OK'
}
function InvokeProjectSyncMaster($Request) {
    AssertGitRoot
    if ((GitResult @('remote','get-url','origin')).stdout.Trim() -ne 'https://github.com/PrtUsr1976/v2rayN.git') { throw 'Unexpected origin.' }
    if ((GitResult @('status','--porcelain')).stdout.Trim()) { throw 'A clean working tree is required before synchronizing master.' }
    Write-Output (GitResult @('fetch','origin','master')).stdout
    $FetchOnly = Field $Request 'fetch_only' $false
    if ($FetchOnly -isnot [bool]) { throw 'fetch_only must be Boolean.' }
    if (-not $FetchOnly) {
        Write-Output (GitResult @('switch','master')).stdout
        Write-Output (GitResult @('pull','--ff-only','origin','master')).stdout
    }
    Write-Output (GitResult @('status','--short','--branch')).stdout
}

function InvokeProjectGitSave($Request) {
    AssertGitRoot
    $Paths = @(GitPaths $Request)
    $Untrack = @(Field $Request 'untrack_paths' @())
    if ((-not $Paths.Count -and -not $Untrack.Count) -or -not (Field $Request 'message' '')) { throw 'Explicit source paths or untrack_paths and message required.' }
    foreach ($Relative in $Untrack) {
        [void](ProjectPath ([string]$Relative))
        if (-not (LocalDataPath ([string]$Relative))) { throw 'untrack_paths must name excluded local data.' }
    }
    $Selected = @($Paths) + @($Untrack)
    $Staged = (GitResult @('diff','--cached','--name-only','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    if (@($Staged | Where-Object { $_ -notin $Selected }).Count) { throw 'Other staged changes exist; refusing mixed commit.' }
    if ($Untrack.Count) {
        & (Join-Path $PSScriptRoot 'Git-Untrack.ps1') -Request ([pscustomobject]@{paths=$Untrack;allowed_staged_paths=$Paths})
    }
    # Already staged deletions remain selected and reviewed, but no longer match git add's index pathspec.
    $Deleted = (GitResult @('diff','--cached','--no-renames','--name-only','--diff-filter=D','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    $ToStage = @($Paths | Where-Object { $_ -notin $Deleted })
    if ($ToStage.Count) { GitStagePaths $ToStage }
    & (Join-Path $PSScriptRoot 'Git-PreCommitCheck.ps1') -Request $Request
    $MessageFile = SessionTempPath ('git/commit-message-'+[Guid]::NewGuid().ToString('N')+'.txt')
    SaveText $MessageFile ([string]$Request.message) 'Utf8' 'LF'
    Write-Output (GitResult @('commit','--file',(ProjectPath $MessageFile))).stdout
}
