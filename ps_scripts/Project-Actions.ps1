param([Parameter(Mandatory=$true)][string]$Action,$Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
if ($env:CODEX_WORKFLOW_LOCK_KIND -notin @('Read','Resources','Infrastructure')) { throw 'Use Invoke-CodexWorkflow.ps1 and a registered request.' }
switch ($Action) {
    'EditSourceFiles' { & (Join-Path $PSScriptRoot 'Project-EditFiles.ps1') -Request $Request; break }
    'PackageFiles' { . (Join-Path $PSScriptRoot 'Project-Git.ps1'); AssertProjectGitPaths $Request; & (Join-Path $PSScriptRoot 'Package-Project.ps1') -Paths @($Request.paths); break }
    'GitStatus' { & (Join-Path $PSScriptRoot 'Git-Project.ps1') -Mode Status -Request $Request; break }
    'GitDiff' {
        $Check=Field $Request 'check_whitespace' $false
        if ($Check -isnot [bool]) { throw 'check_whitespace must be Boolean.' }
        if ($Check) { . (Join-Path $PSScriptRoot 'Git-Common.ps1'); & (Join-Path $PSScriptRoot 'Git-Diff.ps1') -Request $Request -Paths @(GitPaths $Request) -CheckWhitespace }
        else { & (Join-Path $PSScriptRoot 'Git-Project.ps1') -Mode Diff -Request $Request }
        break
    }
    'GitInitialize' { & (Join-Path $PSScriptRoot 'Git-Project.ps1') -Mode Initialize -Request $Request; break }
    'GitConnect' { & (Join-Path $PSScriptRoot 'Git-Project.ps1') -Mode Connect -Request $Request; break }
    'GitSave' { . (Join-Path $PSScriptRoot 'Project-Git.ps1'); AssertProjectGitPaths $Request; AssertProjectGitIdentity -Configure; InvokeProjectGitSave $Request; break }
    'GitAmend' { . (Join-Path $PSScriptRoot 'Project-Git.ps1'); AssertProjectGitPaths $Request; AssertProjectGitIdentity -Configure; & (Join-Path $PSScriptRoot 'Git-Project.ps1') -Mode Amend -Request $Request; break }
    'GitPush' { . (Join-Path $PSScriptRoot 'Project-Git.ps1'); AssertProjectGitIdentity -CheckHead; & (Join-Path $PSScriptRoot 'Git-Project.ps1') -Mode Push -Request $Request; break }
    'GitCompareGithub' { & (Join-Path $PSScriptRoot 'Git-CompareGithub.ps1') -Request $Request; break }
    'GitAuditGithub' { & (Join-Path $PSScriptRoot 'Git-AuditGithub.ps1') -Request $Request; break }
    'GithubInspect' { & (Join-Path $PSScriptRoot 'Inspect-GithubRepository.ps1') -Request $Request; break }
    'GitPreflight' { & (Join-Path $PSScriptRoot 'Git-PreCommitCheck.ps1') -Request $Request; break }
    'GitIdentity' { . (Join-Path $PSScriptRoot 'Project-Git.ps1'); AssertProjectGitIdentity; break }
    'UpstreamUpgrade' { & (Join-Path $PSScriptRoot 'Project-UpstreamUpgrade.ps1') -Request $Request; break }
    'SyncMaster' { . (Join-Path $PSScriptRoot 'Project-Git.ps1'); InvokeProjectSyncMaster $Request; break }
    'TestServiceLib' { . (Join-Path $PSScriptRoot 'Project-V2RayN.ps1'); InvokeV2RayNTests $Request; break }
    'BuildReplacements' { . (Join-Path $PSScriptRoot 'Project-V2RayN.ps1'); InvokeV2RayNBuild $Request; break }
    'CompareXKeenSets' { . (Join-Path $PSScriptRoot 'Project-V2RayN.ps1'); InvokeV2RayNCompare $Request; break }
    'FindCustomChanges' { . (Join-Path $PSScriptRoot 'Project-V2RayN.ps1'); InvokeV2RayNFind $Request; break }
    'InspectRuntime' { & (Join-Path $PSScriptRoot 'Project-RuntimeAudit.ps1') -Request $Request; break }
    'RuntimeLog' { . (Join-Path $PSScriptRoot 'Project-V2RayN.ps1'); InvokeV2RayNRuntimeLog $Request; break }
    'V2RayNStatus' { . (Join-Path $PSScriptRoot 'Project-V2RayN.ps1'); Write-Output ((V2RayNSettings)|ConvertTo-Json -Compress); RunTool (ToolPath (LocalTools) 'dotnet') @('--version') $ProjectRoot 'dotnet-version' @{} @(0) 60; break }
    'WorkflowVerify' { & (Join-Path $PSScriptRoot 'Project-WorkflowValidation.ps1') -Mode Verify -Request $Request; break }
    'WorkflowRegression' { & (Join-Path $PSScriptRoot 'Project-WorkflowValidation.ps1') -Mode Regression -Request $Request; break }
    default { throw ('Unsupported bounded project action: '+$Action) }
}
