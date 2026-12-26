param(
  [string]$ParameterFile,
  [switch]$InitializeChat,
  [switch]$RepairChatLock,
  [switch]$RepairChatJson,
  [switch]$ProbeLockRepair,
  [string]$WriteRequestJson,
  [string]$WriteRequestPath,
  [switch]$QueueRequest,
  [string]$RequestId,
  [string]$WaitForAccess,
  [ValidateSet('Approved','Denied')][string]$AccessDecision,
  [string]$AccessTicket,
  [string]$ChatId=$env:CODEX_THREAD_ID,
  [ValidateRange(0,600)][int]$LockTimeoutSeconds=300
)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
if ($ChatId -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$') { throw 'A valid chat ID is required.' }
if ($ChatId -cne $env:CODEX_THREAD_ID) { throw 'ChatId must equal CODEX_THREAD_ID; another chat service state is private.' }
$env:CODEX_WORKFLOW_CHAT_ID=$ChatId
$env:CODEX_WORKFLOW_REQUEST_MODE=''
$env:CODEX_WORKFLOW_REQUEST_ID=''
. (Join-Path $PSScriptRoot 'Workflow-Locks.ps1')
. (Join-Path $PSScriptRoot 'Workflow-Requests.ps1')
# File access maintenance never claims, stages or dispatches a project action.
if ($WaitForAccess -or $AccessDecision -or $AccessTicket) {
 if ($InitializeChat -or $RepairChatLock -or $RepairChatJson -or $ProbeLockRepair -or $QueueRequest -or $RequestId -or $PSBoundParameters.ContainsKey('ParameterFile') -or $PSBoundParameters.ContainsKey('WriteRequestJson') -or $PSBoundParameters.ContainsKey('WriteRequestPath')) {throw 'Access maintenance cannot be combined with a workflow action.'}
 if ($WaitForAccess) {
  if ($AccessDecision -or $AccessTicket) {throw 'Choose wait or explicit decision acknowledgement.'}
  $Reply=WaitWorkflowAccess $WaitForAccess
  Write-Output ($Reply|ConvertTo-Json -Depth 10 -Compress)
  exit ([int]$Reply.exit_code)
 }
 if (-not $AccessDecision -or -not $AccessTicket) {throw 'AccessDecision and AccessTicket are required together.'}
 $Reply=SetWorkflowAccessDecision $AccessTicket $AccessDecision
 Write-Output ($Reply|ConvertTo-Json -Compress)
 return
}
$ExpectedRelative=SessionTempPath 'command.json'
$Expected=ProjectPath $ExpectedRelative
if (-not $ParameterFile) { $ParameterFile=$ExpectedRelative }
if ((ProjectPath $ParameterFile) -ine $Expected) { throw 'ParameterFile must belong to this chat.' }
$WritingRequest=$PSBoundParameters.ContainsKey('WriteRequestJson') -or $PSBoundParameters.ContainsKey('WriteRequestPath')
if ($WritingRequest -and ($InitializeChat -or ($PSBoundParameters.ContainsKey('WriteRequestJson') -and $PSBoundParameters.ContainsKey('WriteRequestPath')))) { throw 'Choose initialization, inline request or request file.' }
if ($QueueRequest -and -not $WritingRequest) { throw 'QueueRequest requires WriteRequestJson or WriteRequestPath.' }
if (($RequestId -or $QueueRequest) -and ($InitializeChat -or $RepairChatJson -or $RepairChatLock -or $ProbeLockRepair -or $PSBoundParameters.ContainsKey('ParameterFile'))) { throw 'Choose maintenance, default slot, queued staging or explicit request execution.' }
if ($RequestId -and $WritingRequest) { throw 'Stage and execute as separate runner invocations.' }
if ($RepairChatJson -and ($RepairChatLock -or $ProbeLockRepair -or $InitializeChat -or $WritingRequest -or $PSBoundParameters.ContainsKey('ParameterFile') -or $ChatId -cne $env:CODEX_THREAD_ID)) { throw 'JSON repair cannot be combined with another maintenance mode, request, initialization, alternate file or chat.' }
if ($RepairChatLock) {
  if ($InitializeChat -or $WritingRequest -or $PSBoundParameters.ContainsKey('ParameterFile') -or $ChatId -cne $env:CODEX_THREAD_ID) {throw 'Repair cannot be combined with a request, initialization, alternate file or chat.'}
  $RepairReply=RepairWorkflowChatLock ([bool]$ProbeLockRepair) $LockTimeoutSeconds
  Write-Output ($RepairReply|ConvertTo-Json -Compress)
  if ($RepairReply.status -eq 'busy') {exit 2}
  if ($RepairReply.status -notin @('removed','missing','probe_ok')) {exit 3}
  return
}
if ($ProbeLockRepair) {throw 'ProbeLockRepair requires RepairChatLock.'}
# Если замена имени недоступна, записывает тот же запрос через открытый файл.
function OverwriteChatRequest([string]$Json,[string]$RequestId,[string]$RequestAction) {
  $Bytes=$Utf8.GetBytes($Json)
  for ($FallbackAttempt=1;$FallbackAttempt -le 3;$FallbackAttempt++) {
    $Handle=$null;$Before=$null;$Writing=$false;$Backup=''
    try {
      $Handle=[IO.File]::Open($Expected,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::Read)
      $Memory=[IO.MemoryStream]::new()
      try { $Handle.CopyTo($Memory);$Before=$Memory.ToArray() } finally { $Memory.Dispose() }
      $Previous=$Utf8.GetString($Before).TrimStart([char]0xFEFF)|ConvertFrom-Json
      if ([string](Field $Previous 'chat_id' '') -cne $ChatId) { throw 'Existing request chat_id mismatch.' }
      $Backup=SessionTempPath ('backups/requests/'+[Guid]::NewGuid().ToString('N')+'.json')
      $BackupFile=ProjectPath $Backup
      [void][IO.Directory]::CreateDirectory((Split-Path -Parent $BackupFile))
      [IO.File]::WriteAllBytes($BackupFile,$Before)
      $Writing=$true;$Handle.Position=0
      $Handle.Write($Bytes,0,$Bytes.Length);$Handle.SetLength($Bytes.Length);$Handle.Flush($true)
      return [pscustomobject]@{chat_id=$ChatId;id=$RequestId;action=$RequestAction;status='staged';command=$ExpectedRelative;attempts=3;fallback_attempts=$FallbackAttempt;write_method='overwrite';backup=$Backup}
    } catch {
      $OriginalError=$_
      if ($Writing -and $null -ne $Before) {
        try { $Handle.Position=0;$Handle.Write($Before,0,$Before.Length);$Handle.SetLength($Before.Length);$Handle.Flush($true) }
        catch { throw ('Request write and restore failed; original bytes are in '+$Backup+'. '+$OriginalError.Exception.Message) }
      }
      $Cause=$OriginalError.Exception
      while ($null -ne $Cause.InnerException) { $Cause=$Cause.InnerException }
      $Retry=($Cause -is [UnauthorizedAccessException]) -or ($Cause -is [IO.IOException] -and ($Cause.HResult -band 65535) -in @(5,32,33))
      if (-not $Retry -or $FallbackAttempt -eq 3) { throw ('Request replacement and overwrite failed; use the Codex approval flow if access is required. '+$OriginalError.Exception.Message) }
    } finally { if ($null -ne $Handle) { $Handle.Dispose() } }
    Start-Sleep -Milliseconds (500*$FallbackAttempt)
  }
}
# Записывает только полный запрос своего чата; действие выполняется отдельным запуском.
function SaveChatRequest([string]$Json) {
  $Json=$Json.Trim()
  if (-not $Json -or $Json -match '[\r\n]' -or $Utf8.GetByteCount($Json) -gt 32MB) { throw 'A compact one-line JSON request up to 32 MiB is required.' }
  $Data=$Json|ConvertFrom-Json -Depth 100
  if ([string](Field $Data 'chat_id' '') -cne $ChatId) { throw 'Request chat_id mismatch.' }
  $RequestId=[string](Field $Data 'id' '')
  $RequestAction=[string](Field $Data 'action' '')
  if ($RequestId -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,119}$' -or $RequestAction -notmatch '^[A-Za-z][A-Za-z0-9_]{0,79}$') { throw 'A valid request id and action are required.' }
  $Staging=ProjectPath (SessionTempPath ('scratch/request-'+[Guid]::NewGuid().ToString('N')+'.json'))
  try {
    for ($Attempt=1;$Attempt -le 3;$Attempt++) {
      try {
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Staging))
        [IO.File]::WriteAllText($Staging,$Json,$Utf8)
        [IO.File]::Move($Staging,$Expected,$true)
        return [pscustomobject]@{chat_id=$ChatId;id=$RequestId;action=$RequestAction;status='staged';command=$ExpectedRelative;attempts=$Attempt;fallback_attempts=0;write_method='replace'}
      } catch {
        $Cause=$_.Exception
        while ($null -ne $Cause.InnerException) { $Cause=$Cause.InnerException }
        $Retry=($Cause -is [UnauthorizedAccessException]) -or ($Cause -is [IO.IOException] -and ($Cause.HResult -band 65535) -in @(5,32,33))
        if (-not $Retry) { throw }
        if ($Attempt -eq 3) { return (OverwriteChatRequest $Json $RequestId $RequestAction) }
        Start-Sleep -Milliseconds (500*$Attempt)
      }
    }
  } finally {
    if ([IO.File]::Exists($Staging)) {
      try { [IO.File]::Delete($Staging) } catch { Write-Warning 'Own request staging file could not be removed.' }
    }
  }
}
$Id='';$Action='';$Status='error';$Message='';$Lock=$null;$ActionLocks=$null;$Plan=$null;$MaintenanceLock=$null;$Claim=$null
$WriteReply=$false;$ActionStarted=$false
$Log=[Collections.Generic.List[string]]::new()
$RunnerHash=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
$CommonFile=Join-Path $PSScriptRoot 'Project-Common.ps1'
$CommonHash=(Get-FileHash -LiteralPath $CommonFile -Algorithm SHA256).Hash
$LockModuleFile=Join-Path $PSScriptRoot 'Workflow-Locks.ps1'
$LockModuleHash=(Get-FileHash -LiteralPath $LockModuleFile -Algorithm SHA256).Hash
$WorkflowStamp=WorkflowContextStamp
try {
  [void][IO.Directory]::CreateDirectory((ProjectPath 'temp_fldr'))
  $Watch=[Diagnostics.Stopwatch]::StartNew()
  $MaintenanceLock=EnterWorkflowLock (ChatTempPath 'control/maintenance.runner.lock') (-not [bool]$RepairChatJson) $Watch $LockTimeoutSeconds $(if ($RepairChatJson) {'X'} else {'S'})
  $Lock=EnterWorkflowLock (ChatTempPath 'runner.lock') $false $Watch $LockTimeoutSeconds
  if ($RunnerHash -ne (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash -or $CommonHash -ne (Get-FileHash -LiteralPath $CommonFile -Algorithm SHA256).Hash -or $LockModuleHash -ne (Get-FileHash -LiteralPath $LockModuleFile -Algorithm SHA256).Hash) { throw 'Runner code changed while waiting; reload it before a new request.' }
  if ($WorkflowStamp -cne (WorkflowContextStamp)) { throw 'Workflow scripts or configuration changed while waiting; reload before a new request.' }
  if ($RepairChatJson) {
    $Claims=@(('file|'+(ProjectPath (SessionTempPath 'command.json'))),('file|'+(ProjectPath (SessionTempPath 'result.json'))),('file|'+(ProjectPath (SessionTempPath 'scratch'))))
    $Plan=WorkflowPlan @() $Claims
    $ActionLocks=EnterWorkflowActionLocks $Plan $Watch $LockTimeoutSeconds
    if ($RunnerHash -cne (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash -or $CommonHash -cne (Get-FileHash -LiteralPath $CommonFile -Algorithm SHA256).Hash -or $LockModuleHash -cne (Get-FileHash -LiteralPath $LockModuleFile -Algorithm SHA256).Hash -or $WorkflowStamp -cne (WorkflowContextStamp)) { throw 'Workflow code changed while waiting for JSON repair.' }
    $RepairReply=RepairWorkflowChatJson
    $Status='ok'
    Write-Output ($RepairReply|ConvertTo-Json -Depth 8 -Compress)
    return
  }
  $Initialization=InitializeChatFiles
  $WriteReply=$false
  if ($InitializeChat) { Write-Output ($Initialization|ConvertTo-Json -Compress);return }
  if ($WritingRequest) {
    if ($PSBoundParameters.ContainsKey('WriteRequestPath')) {
      $InputFile=ProjectPath $WriteRequestPath
      $ScratchPrefix=(ProjectPath (SessionTempPath 'scratch'))+'\'
      if (-not $InputFile.StartsWith($ScratchPrefix,[StringComparison]::OrdinalIgnoreCase) -or (Get-Item -LiteralPath $InputFile).Length -gt 32MB) { throw 'Request input must be in this chat scratch directory and at most 32 MiB.' }
      $WriteRequestJson=[IO.File]::ReadAllText($InputFile,$Utf8)
    }
    Write-Output ((RegisterWorkflowRequest $WriteRequestJson ([bool]$QueueRequest))|ConvertTo-Json -Compress)
    return
  }
  $Claim=ClaimWorkflowRequest $RequestId
  $Request=$Claim.request
  $WriteReply=$true
  # Claim is durable before the registry gate is released. A second process cannot replay it.
  $Lock.Dispose();$Lock=$null
  $env:CODEX_WORKFLOW_REQUEST_MODE=$Claim.mode
  $env:CODEX_WORKFLOW_REQUEST_ID=WorkflowRequestId ([string]$Request.id)
  $Id=[string]$Request.id;$Action=[string]$Request.action
  if ($Action -notmatch '^[A-Za-z][A-Za-z0-9_]{0,79}$') { throw 'A valid action is required.' }
  if ($Id -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,119}$') { throw 'A unique request ID is required.' }
  if ([string](Field $Request 'chat_id' '') -cne $ChatId) { throw 'Request chat_id mismatch.' }
  if ([string](Field $Request 'root' 'project') -ne 'project' -and $Action -notin @('ReadText','FileHashes','EditFiles')) { throw 'The root option is supported by ReadText, FileHashes and EditFiles only.' }
  # Явный список совместимых действий сохраняет контракт существующего проекта.
  $Overrides=@()
  $LayoutFile=ProjectPath 'project-layout.json'
  if (Test-Path -LiteralPath $LayoutFile -PathType Leaf) {
    $Layout=[IO.File]::ReadAllText($LayoutFile,$Utf8)|ConvertFrom-Json
    $Overrides=@(Field (Field $Layout 'runner') 'project_action_overrides' @())
  }
  $AllowedOverrides=@('CopyProjectFiles','ListProjectFiles','FindProjectFiles','ReadZipText','ProjectLayoutCheck','ProjectCheck','PackageFiles','DeleteFiles','DeleteEmptyDirectories')
  foreach ($Name in $Overrides) { if ($Name -notin $AllowedOverrides) { throw ('Core action cannot be overridden: '+$Name) } }
  $Plan=CoreWorkflowLockPlan $Action $Request $Overrides
  $PlanStamp=WorkflowContextStamp $Plan
  $ActionLocks=EnterWorkflowActionLocks $Plan $Watch $LockTimeoutSeconds
  if ($RunnerHash -ne (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash -or $CommonHash -ne (Get-FileHash -LiteralPath $CommonFile -Algorithm SHA256).Hash -or $LockModuleHash -ne (Get-FileHash -LiteralPath $LockModuleFile -Algorithm SHA256).Hash) { throw 'Runner code changed while waiting; reload it before a new request.' }
  if ($WorkflowStamp -cne (WorkflowContextStamp)) { throw 'Workflow scripts or configuration changed while waiting; reload before a new request.' }
  if ($PlanStamp -cne (WorkflowContextStamp $Plan)) { throw 'Action dependencies changed while waiting; reload before a new request.' }
  $env:CODEX_WORKFLOW_LOCK_KIND=[string]$Plan.kind
  $ActionStarted=$true
  & {
    if ($Action -in $Overrides) {
      $ProjectActions=ProjectPath 'ps_scripts/Project-Actions.ps1'
      if (-not (Test-Path -LiteralPath $ProjectActions -PathType Leaf)) { throw 'Configured project action extension is missing.' }
      & $ProjectActions -Action $Action -Request $Request
      return
    }
    switch ($Action) {
      'ChatReady' { Write-Output ('CHAT_READY '+(CurrentChatId));break }
      'FileRoots' { ListFileRoots;break }
      'RunExternalTool' { & (Join-Path $PSScriptRoot 'Run-ExternalTool.ps1') -Request $Request;break }
      'ProjectExtend' { & (Join-Path $PSScriptRoot 'Extend-Project.ps1') -Request $Request;break }
      'CopyProjectFiles' {
        $BackupRoot=(ProjectPath (SessionTempPath 'backups'))+'\'
        foreach ($Item in @($Request.items)) {
          $Source=ProjectPath ([string]$Item.source);$Destination=ProjectPath ([string]$Item.destination)
          if (-not $Destination.StartsWith($BackupRoot,[StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $Destination)) { throw 'A new backup destination for this chat is required.' }
          [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Destination))
          [IO.File]::Copy($Source,$Destination,$false)
        }
        break
      }
      'ReadText' { & (Join-Path $PSScriptRoot 'Read-Text.ps1') -Request $Request;break }
      'ListProjectFiles' { ProjectFiles ([string]$Request.path) | ForEach-Object { $_.FullName.Substring($ProjectRoot.Length+1) };break }
      'FindProjectFiles' { & (Join-Path $PSScriptRoot 'Find-ProjectFiles.ps1') -Request $Request;break }
      'FindText' { & (Join-Path $PSScriptRoot 'Find-Text.ps1') -Request $Request;break }
      'EditFiles' { & (Join-Path $PSScriptRoot 'Edit-TextFile.ps1') -Request $Request;break }
      'ConvertTextEncoding' { & (Join-Path $PSScriptRoot 'Convert-TextEncoding.ps1') -Request $Request;break }
      'NormalizeLineEndings' { & (Join-Path $PSScriptRoot 'Normalize-LineEndings.ps1') -Request $Request;break }
      'ScriptCheck' { & (Join-Path $PSScriptRoot 'Check-Scripts.ps1') -Request $Request;break }
      'FileHashes' { & (Join-Path $PSScriptRoot 'Get-FileHashes.ps1') -Request $Request;break }
      'Manifest' { & (Join-Path $PSScriptRoot 'Update-ProjectManifest.ps1') -Request $Request;break }
      'ReadZipText' { & (Join-Path $PSScriptRoot 'Read-ZipText.ps1') -Request $Request;break }
      'ProjectLayoutCheck' { & (Join-Path $PSScriptRoot 'Test-ProjectLayout.ps1');break }
      'ProjectCheck' { & (Join-Path $PSScriptRoot 'Check-Project.ps1');break }
      'PackageFiles' { & (Join-Path $PSScriptRoot 'Package-Project.ps1') -Paths @($Request.paths);break }
      'ProjectProcesses' { & (Join-Path $PSScriptRoot 'Manage-ProjectProcesses.ps1') -Request $Request;break }
      'ClearTemp' { & (Join-Path $PSScriptRoot 'Clear-CodexTemp.ps1') -Request $Request;break }
      'DeleteFiles' { & (Join-Path $PSScriptRoot 'Delete-ProjectFiles.ps1') -Request $Request;break }
      'DeleteEmptyDirectories' { & (Join-Path $PSScriptRoot 'Delete-ProjectFiles.ps1') -Request $Request -EmptyDirectories;break }
      default {
        $ProjectActions=ProjectPath 'ps_scripts/Project-Actions.ps1'
        if (-not (Test-Path -LiteralPath $ProjectActions -PathType Leaf)) { throw ('Unsupported bounded action: '+$Action) }
        & $ProjectActions -Action $Action -Request $Request
        break
      }
    }
  } 2>&1 | ForEach-Object { $Log.Add([string]$_);Write-Output $_ }
  $Status='ok'
} catch {
  $Message=$_.Exception.Message+' '+$_.ScriptStackTrace
  $Log.Add($Message)
} finally {
  try {
    if ($WriteReply) {
    if ($Claim.mode -eq 'serial') { $Lock=EnterWorkflowLock (ChatTempPath 'runner.lock') $false ([Diagnostics.Stopwatch]::StartNew()) $LockTimeoutSeconds }
    $LogText=($Log -join [Environment]::NewLine)+[Environment]::NewLine
    $Result=[ordered]@{schema_version=3;chat_id=$ChatId;id=$Id;action=$Action;status=$Status;message=$Message;action_started=$ActionStarted;lock_kind=[string](Field $Plan 'kind' '');mode=$Claim.mode;request_sha256=$Claim.sha256;log=(WorkflowRequestPath $Id 'log.txt');result=$Claim.result}
    CompleteWorkflowRequest ([pscustomobject]$Result) $LogText
    SaveText (SessionTempPath 'log') $LogText
    SaveText (SessionTempPath 'result.json') ($Result|ConvertTo-Json -Depth 10)
    # Queued workers never replace the default slot or its result.
    }
  } finally {
    if ($null -ne $ActionLocks) { for ($LockIndex=$ActionLocks.Count-1;$LockIndex -ge 0;$LockIndex--) { $ActionLocks[$LockIndex].Dispose() } }
    if ($null -ne $Lock) { $Lock.Dispose() }
    if ($null -ne $MaintenanceLock) { $MaintenanceLock.Dispose() }
  }
}
if ($Status -ne 'ok') { throw $Message }

