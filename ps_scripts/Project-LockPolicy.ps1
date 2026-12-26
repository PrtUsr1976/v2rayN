param([string]$Action,$Request)
. (Join-Path $PSScriptRoot 'Project-V2RayN.ps1')
$Context = @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-LockPolicy.ps1','ps_scripts/Project-V2RayN.ps1','project-layout.json','toolchains.local.json') | ForEach-Object { ProjectPath $_ }
if ($Action -in @('GitStatus','GitDiff','GitInitialize','GitConnect','GitSave','GitAmend','GitPush','GitCompareGithub','GitAuditGithub','GithubInspect','GitIdentity','GitPreflight')) {
    $Effective = if ($Action -in @('GitIdentity','GitPreflight')) { 'GitStatus' } else { $Action }
    $Plan = & (Join-Path $PSScriptRoot 'Git-LockPolicy.ps1') -Action $Effective -Request $Request
    $Plan.context_files = @($Plan.context_files) + $Context + @((ProjectPath 'ps_scripts/Project-Git.ps1'),(ProjectPath '.gitmodules'))
    return $Plan
}
switch ($Action) {
    'EditSourceFiles' {
        $Write = @()
        $Read = @()
        foreach ($Operation in @($Request.operations)) {
            $File = ActionFilePath $Request ([string]$Operation.path) $true
            if ((WorkflowLockFile $File) -or (WorkflowJournalFile $File)) { throw 'Protected workflow file.' }
            $Write += 'file|'+$File
            foreach ($Property in $Operation.PSObject.Properties) {
                if ($Property.Name -match '_path$' -and $Property.Value) { $Read += 'file|'+(ProjectPath ([string]$Property.Value)) }
            }
        }
        if (-not $Write.Count) { throw 'Explicit file operations required.' }
        return (WorkflowPlan $Read $Write @($Context+(ProjectPath 'ps_scripts/Project-EditFiles.ps1')))
    }
    'PackageFiles' {
        . (Join-Path $PSScriptRoot 'Project-Git.ps1')
        AssertProjectGitPaths $Request
        $Read = @($Request.paths | ForEach-Object { 'file|'+(ProjectPath ([string]$_)) })
        if (-not $Read.Count) { throw 'Explicit source/document files are required.' }
        return (WorkflowPlan $Read @('file|'+(ProjectPath (SessionTempPath 'scratch/packages'))) @($Context+(ProjectPath 'ps_scripts/Project-Git.ps1')+(ProjectPath 'ps_scripts/Git-Common.ps1')+(ProjectPath 'ps_scripts/Package-Project.ps1')))
    }
    'UpstreamUpgrade' {
        $Dependencies = @($Context+(ProjectPath 'ps_scripts/Project-UpstreamUpgrade.ps1')+(ProjectPath 'ps_scripts/Project-Git.ps1')+(ProjectPath 'ps_scripts/Git-Common.ps1'))
        if ([string](Field $Request 'operation' 'Inspect') -in @('CreateBranch','Merge')) {
            $Plan = WorkflowInfrastructurePlan 'Creates the requested v7_25_6 branch or merges the pinned upstream tag, which may replace source and infrastructure paths.'
            $Plan.context_files = $Dependencies
            return $Plan
        }
        $Read = @('git','project-sources',('file|'+(ProjectPath 'working_data/upstream/v2rayN')),('file|'+(ProjectPath 'working_data/xkeen2_1_conf')))
        if ([string](Field $Request 'operation' 'Inspect') -eq 'Fetch') { return (WorkflowPlan $Read @('git') $Dependencies) }
        return (WorkflowPlan $Read @() $Dependencies)
    }
    'SyncMaster' {
        if (Field $Request 'fetch_only' $false) { return (WorkflowPlan @() @('git') @($Context+(ProjectPath 'ps_scripts/Project-Git.ps1'))) }
        return (WorkflowInfrastructurePlan 'Switches repository branches and can replace the installed runner and path policies.')
    }
    'TestServiceLib' {
        $Configuration = V2RayNConfiguration $Request
        $Sources = @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-V2RayN.ps1') + @(V2RayNInputs $Action)
        $Dotnet = ToolPath (LocalTools) 'dotnet'
        $Read = @('file|'+(Split-Path -Parent $Dotnet))
        $Write = @('v2rayn-dotnet-environment',('file|'+(Join-Path ([Environment]::GetFolderPath('UserProfile')) '.nuget/packages')),('file|'+(ProjectPath ((DataPaths).component_data+'/tests/'+$Request.id))))
        foreach ($Project in @('ServiceLib','ServiceLib.UdpTest','ServiceLib.Tests')) { foreach ($Directory in @('bin','obj')) { $Write += 'file|'+(ProjectPath ('v2rayN/'+$Project+'/'+$Directory)) } }
        return (WorkflowSourcePlan $Sources $Read $Write $Context)
    }
    'BuildReplacements' {
        # The build receipt hashes the complete application source tree.
        $Sources = @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-V2RayN.ps1') + @(V2RayNFiles @('v2rayN'))
        $Read = @('file|'+(Split-Path -Parent (ToolPath (LocalTools) 'dotnet')))
        $Delivery = V2RayNDelivery
        $Write = @('v2rayn-dotnet-environment',('file|'+(Join-Path ([Environment]::GetFolderPath('UserProfile')) '.nuget/packages')),('file|'+(ProjectPath ([string](V2RayNSettings).replacement_output))),('file|'+(ProjectPath ((DataPaths).component_data+'/build'))))
        if ($null -ne $Delivery) { $Write += 'file|'+$Delivery.path }
        foreach ($Project in @('ServiceLib','ServiceLib.UdpTest','v2rayN','AmazTool')) { foreach ($Directory in @('bin','obj')) { $Write += 'file|'+(ProjectPath ('v2rayN/'+$Project+'/'+$Directory)) } }
        return (WorkflowSourcePlan $Sources $Read $Write $Context)
    }
    'CompareXKeenSets' {
        $Read = @(('file|'+(V2RayNExternalPath $Request 'reference_root' 'reference_path' 'examples/xkeen_sets')),('file|'+(V2RayNExternalPath $Request 'actual_root' 'actual_path' 'examples/xkeen_sets_new')))
        return (WorkflowSourcePlan @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-V2RayN.ps1') $Read @('file|'+(ProjectPath (SessionTempPath 'scratch/xkeen-comparison.json'))) $Context)
    }
    'InspectRuntime' {
        $Relative = [string](Field $Request 'runtime_path' 'working_data/v_work/v2rayN')
        if (-not (LocalDataPath $Relative)) { throw 'Runtime inspection is limited to working_data.' }
        $Read = @('file|'+(ProjectPath $Relative),('file|'+(ProjectPath ((DataPaths).component_data+'/build/replacement-receipt.json'))))
        $Write = @('file|'+(ProjectPath ((DataPaths).component_data+'/runtime_audit/'+$Request.id+'.json')))
        return (WorkflowSourcePlan @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-RuntimeAudit.ps1') $Read $Write $Context)
    }
    'RuntimeLog' {
        $Directory = V2RayNExternalPath $Request 'runtime_root' 'runtime_path' '.'
        return (WorkflowSourcePlan @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-V2RayN.ps1') @('file|'+(Join-Path $Directory 'guiLogs')) @() $Context)
    }
    'FindCustomChanges' { return (WorkflowPlan @('project-sources','git') @() @($Context+(ProjectPath 'ps_scripts/Git-Common.ps1'))) }
    'V2RayNStatus' { return (WorkflowSourcePlan @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-V2RayN.ps1') @('file|'+(ToolPath (LocalTools) 'dotnet')) @() $Context) }
    'WorkflowVerify' {
        $Read = @('project-sources',('file|'+(ProjectPath 'project_items/v2rayn/reports/SOURCE_BASELINE.json')),('file|'+(ProjectPath (ChatTempPath 'command.json'))),('file|'+(ProjectPath (ChatTempPath 'result.json'))))
        return (WorkflowPlan $Read @('file|'+(ProjectPath (SessionTempPath 'scratch/workflow-verification.json'))) @($Context+(ProjectPath 'ps_scripts/Project-WorkflowValidation.ps1')+(ProjectPath 'ps_scripts/WORKFLOW_RUNTIME.json')))
    }
    'WorkflowRegression' {
        $Skill = [IO.Path]::GetFullPath([string](LocalTools).project_skill.path)
        $Library = ReadWorkflowText (Join-Path $Skill 'assets/SCRIPT_LIBRARY.json') $Utf8 'external_tools' | ConvertFrom-Json
        $Base = ReadWorkflowText (Join-Path $Skill 'assets/BASE_MANIFEST.json') $Utf8 'external_tools' | ConvertFrom-Json
        $Names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $Queue = [Collections.Generic.Stack[string]]::new()
        foreach ($Name in @($Library.base)+@('Test-Toolkit.ps1')) { $Queue.Push($Name) }
        $Members = @('scripts/Test-WorkflowResources.ps1','scripts/Test-ToolkitCompatibility.ps1','scripts/Invoke-NewProject.ps1','assets/SCRIPT_LIBRARY.json','assets/BASE_MANIFEST.json','assets/BASE_SELECTION.json','PACKAGE_MANIFEST.json','SKILL.md','new-project.txt') + @($Base.files | ForEach-Object source)
        while ($Queue.Count) {
            $Name = $Queue.Pop()
            if (-not $Names.Add($Name)) { continue }
            $Entry = @($Library.files | Where-Object name -CEQ $Name)[0]
            $Members += [string]$Entry.source
            foreach ($Dependency in @($Entry.requires)+@($Entry.dynamic_dependencies)) {
                if (@($Library.files | Where-Object name -CEQ $Dependency).Count -eq 1) { $Queue.Push([string]$Dependency) }
            }
        }
        $External = @($Members | Sort-Object -Unique | ForEach-Object { Join-Path $Skill $_ }) + @(Get-ChildItem -LiteralPath (Join-Path $Skill 'assets/runtime') -File | ForEach-Object FullName)
        $Read = @($External | ForEach-Object { 'file|'+$_ }) + @('file|'+$PSHOME)
        return (WorkflowSourcePlan @('ps_scripts/Project-Actions.ps1','ps_scripts/Project-V2RayN.ps1','ps_scripts/Project-WorkflowValidation.ps1') $Read @('file|'+(ProjectPath (ChatTempPath 'scratch'))) @($Context+$External))
    }
    default { throw ('No trusted resource policy for '+$Action) }
}
