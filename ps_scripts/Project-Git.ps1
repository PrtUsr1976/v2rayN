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
