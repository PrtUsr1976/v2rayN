param([ValidateSet('Verify','Regression')][string]$Mode,$Request)
. (Join-Path $PSScriptRoot 'Project-V2RayN.ps1')
if ($Mode -eq 'Regression') {
    $Tools = LocalTools
    $Skill = [IO.Path]::GetFullPath([string]$Tools.project_skill.path)
    $Suite = [string](Field $Request 'suite' 'All')
    if ($Suite -notin @('All','Toolkit')) { throw 'suite must be All or Toolkit.' }
    $Name = if ($Suite -eq 'Toolkit') { 'Test-ToolkitCompatibility.ps1' } else { 'Test-WorkflowResources.ps1' }
    $Script = Join-Path $Skill ('scripts/'+$Name)
    # Fixtures use the own-chat scratch root to keep nested Windows CWDs short.
    $FixtureEnvironment = @{CODEX_WORKFLOW_REQUEST_MODE='';CODEX_WORKFLOW_REQUEST_ID=''}
    RunTool (Join-Path $PSHOME 'pwsh.exe') @('-NoProfile','-File',$Script,'-ProjectRootPath',$ProjectRoot) $ProjectRoot 'workflow-resource-regression' $FixtureEnvironment @(0) 900
    return
}
$Imports = ReadWorkflowText (ProjectPath 'ps_scripts/WORKFLOW_RUNTIME.json') $Utf8 | ConvertFrom-Json
$Canonical = 0
foreach ($Entry in $Imports.files) {
    if (Field $Entry 'customized' $false) { continue }
    $File = ProjectPath ([string]$Entry.path)
    if ((Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -cne $Entry.sha256 -or (Get-Item -LiteralPath $File).Length -ne $Entry.bytes) { throw ('Canonical runtime differs: '+$Entry.path) }
    $Canonical++
}
$RuntimeOnly = Field $Request 'runtime_only' $false
if ($RuntimeOnly -isnot [bool]) { throw 'runtime_only must be Boolean.' }
$Current = @(V2RayNFiles @('v2rayN'))
if (-not $RuntimeOnly) {
    $Baseline = 'project_items/v2rayn/reports/SOURCE_BASELINE.json'
    $Before = @(ReadWorkflowText (ProjectPath $Baseline) $Utf8 | ConvertFrom-Json)
    if ($Before.Count -ne $Current.Count -or @(Compare-Object @($Before.path) $Current).Count) { throw 'Application source membership differs from migration baseline.' }
    foreach ($Entry in $Before) {
        if ((Get-FileHash -LiteralPath (ProjectPath $Entry.path) -Algorithm SHA256).Hash -cne $Entry.sha256) { throw ('Application source changed: '+$Entry.path) }
    }
}
function ServiceState {
    $Map = [ordered]@{}
    foreach ($Name in @('command.json','result.json')) {
        $File = ProjectPath (ChatTempPath $Name)
        $Text = ReadWorkflowText $File $Utf8
        $Map[$Name] = [ordered]@{sha256=(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash;ticks=(Get-Item -LiteralPath $File).LastWriteTimeUtc.Ticks}
    }
    return ($Map|ConvertTo-Json -Depth 5 -Compress)
}
$Initial = ServiceState
for ($Index=0;$Index -lt 2;$Index++) {
    $Result = CaptureTool (Join-Path $PSHOME 'pwsh.exe') @('-NoProfile','-File',(ProjectPath 'ps_scripts/Invoke-CodexWorkflow.ps1'),'-InitializeChat') $ProjectRoot 'workflow-initialize-check' @{} @(0) 60
    $Reply = $Result.stdout | ConvertFrom-Json
    if ($Reply.chat_id -cne (CurrentChatId)) { throw 'Initialization chat mismatch.' }
}
if ((ServiceState) -cne $Initial) { throw 'Repeated initialization changed command/result bytes or timestamps.' }
$Result = [ordered]@{canonical_runtime_files=$Canonical;application_source_files=$Current.Count;application_baseline_checked=(-not $RuntimeOnly);application_sources_unchanged=$(if ($RuntimeOnly) {$null} else {$true});initialization_idempotent=$true;git_changes_performed=$false;application_build='not performed by WorkflowVerify'}
SaveText (SessionTempPath 'scratch/workflow-verification.json') ($Result|ConvertTo-Json)
Write-Output ($Result|ConvertTo-Json -Compress)
