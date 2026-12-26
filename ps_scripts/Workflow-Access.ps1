# Shared file-access retry and approval-wait protocol. No actions or elevation are executed here.
# Poll internally; expose only state changes and one compact summary per five-minute probe.
function WorkflowAccessPolicy {
 return [pscustomobject]@{attempts=12;retry_seconds=10;approval_probe_seconds=300;decision_poll_seconds=1}
}
function WorkflowAccessTime($Value) {
 if ($Value -is [DateTimeOffset]) {return $Value}
 if ($Value -is [DateTime]) {return [DateTimeOffset]::new($Value)}
 return [DateTimeOffset]::Parse([string]$Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
}
function WorkflowAccessCause($Exception) {
 while ($null -ne $Exception.InnerException) {$Exception=$Exception.InnerException}
 return $Exception
}
function WorkflowAccessDenied($Exception) {
 $Cause=WorkflowAccessCause $Exception
 return ($Cause -is [UnauthorizedAccessException] -or ($Cause -is [IO.IOException] -and ($Cause.HResult -band 65535) -eq 5))
}
function WorkflowAccessPaths([string]$Id) {
 if ($Id -notmatch '^[a-f0-9]{32}(?:-[swm])?$') {throw 'Invalid access ticket ID.'}
 if ($Id.EndsWith('-s')) {$Base=ChatTempPath ('scratch/access/'+$Id)}
 elseif ($Id.EndsWith('-w')) {$Base=WorkflowPath ('access/'+(CurrentChatId)+'/'+$Id)}
 else {$Base=ChatTempPath ('control/access/'+$Id)}
 return [pscustomobject]@{ticket=(ProjectPath ($Base+'.json'));decision=(ProjectPath ($Base+'.decision.json'));result=(ProjectPath ($Base+'.result.json'));progress=(ProjectPath ($Base+'.progress.json'));memory=$Id.EndsWith('-m')}
}
function WriteWorkflowAccessRecord([string]$Path,$Data,[bool]$Immutable=$true) {
 [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Path))
 $Bytes=$Utf8.GetBytes(($Data|ConvertTo-Json -Depth 12 -Compress))
 $Mode=if ($Immutable) {[IO.FileMode]::CreateNew} else {[IO.FileMode]::Create}
 $Stream=[IO.File]::Open($Path,$Mode,[IO.FileAccess]::Write,[IO.FileShare]::Read)
 try {$Stream.Write($Bytes,0,$Bytes.Length);$Stream.Flush($true)} finally {$Stream.Dispose()}
}
# Resolve only a named, currently configured root. Internal workflow journals use ProjectPath.
function WorkflowAccessTarget([string]$Target,[string]$Access='Read',[string]$RootName='project') {
 if ($Access -notin @('Read','ReadWrite','Write')) {throw 'Invalid file access mode.'}
 if ($RootName -ceq 'project') {return (ProjectPath $Target)}
 return (ActionFilePath ([pscustomobject]@{root=$RootName}) $Target ($Access -ne 'Read'))
}
function WorkflowAccessTicketTarget($Ticket) {
 $RootName=[string](Field $Ticket 'root' 'project')
 $Resolved=WorkflowAccessTarget ([string]$Ticket.target) ([string]$Ticket.access) $RootName
 if ($Resolved -cne [string]$Ticket.full_path) {throw 'Access ticket root or resolved target changed.'}
 return $Resolved
}
function NewWorkflowAccessTicket([string]$Target,[string]$Access='Read',[int]$Attempts=12,[string]$RootName='project') {
 if ($Access -notin @('Read','ReadWrite','Write')) {throw 'Invalid file access mode.'}
 $Full=WorkflowAccessTarget $Target $Access $RootName;$Key=[Guid]::NewGuid().ToString('N');$Policy=WorkflowAccessPolicy;$LastFailure=$null
 # These are private metadata locations, not alternative routes to the requested file.
 foreach ($Suffix in @('','-s','-w')) {
  $Id=$Key+$Suffix;$Paths=WorkflowAccessPaths $Id
  $Ticket=[ordered]@{schema_version=1;chat_id=CurrentChatId;id=$Id;status='approval_required';root=$RootName;target=$Target;full_path=$Full;access=$Access;attempts=$Attempts;created_utc=[DateTime]::UtcNow.ToString('o');probe_interval_seconds=$Policy.approval_probe_seconds;request_id=[string]$env:CODEX_WORKFLOW_REQUEST_ID;pid=$PID;scope='File access only; no action replay, ACL edits, deletion or elevation'}
  try {WriteWorkflowAccessRecord $Paths.ticket $Ticket}
  catch {
   if (-not (WorkflowAccessDenied $_.Exception)) {throw}
   $LastFailure=$_.Exception
   continue
  }
  if ($Suffix) {Write-Warning ('WORKFLOW_ACCESS_STATE_FALLBACK id='+$Id+'; only private wait metadata uses the fallback location.')}
  Write-Warning ('WORKFLOW_ACCESS_APPROVAL_REQUIRED '+($Ticket|ConvertTo-Json -Compress))
  return [pscustomobject]$Ticket
 }
 return (NewWorkflowMemoryTicket $Ticket ($Key+'-m'))
}
function NewWorkflowAccessFailure([string]$Target,$Exception,[int]$Attempts,[string]$Access='Read',[string]$RootName='project') {
 $Failure=[IO.IOException]::new(('File access denied after '+$Attempts+' attempts: '+$Target),$Exception)
 try {
  $Ticket=NewWorkflowAccessTicket $Target $Access $Attempts $RootName
  $Failure.Data['WorkflowAccessTicket']=$Ticket.id
 } catch {
  Write-Warning ('Access ticket could not be saved; original failure retained: '+$_.Exception.Message)
 }
 $Failure.Data['WorkflowAccessRequired']=$true;$Failure.Data['WorkflowAccessTarget']=$Target
 return $Failure
}
function AssertWorkflowAccessIdentity([string]$Expected,[string]$Target,[string]$Access,[string]$RootName) {
 if ((WorkflowAccessTarget $Target $Access $RootName) -cne $Expected) {throw 'File access root or target changed during the access cycle.'}
}
function InvokeWorkflowFileAccess([scriptblock]$Operation,[string]$Target,[string]$Access='Read',[scriptblock]$Sleep={param($Seconds) Start-Sleep -Seconds $Seconds},[scriptblock]$Wait={param($Id,$OpenProbe) WaitWorkflowAccess $Id -Probe $OpenProbe},[string]$RootName='project') {
 $Policy=WorkflowAccessPolicy
 $FullTarget=WorkflowAccessTarget $Target $Access $RootName
 for ($Attempt=1;$Attempt -le $Policy.attempts;$Attempt++) {
  try {
   AssertWorkflowAccessIdentity $FullTarget $Target $Access $RootName
   $WorkflowOpenedValue=& $Operation
   if ($Attempt -gt 1) {Write-Warning ('WORKFLOW_ACCESS_RESTORED target='+$Target+'; attempts='+$Attempt+'; only the file open was retried.')}
   return $WorkflowOpenedValue
  }
  catch {
   if (-not (WorkflowAccessDenied $_.Exception)) {throw}
   if ($Attempt -eq $Policy.attempts) {
    $Failure=NewWorkflowAccessFailure $Target $_.Exception $Attempt $Access $RootName
    if (-not $Failure.Data.Contains('WorkflowAccessTicket')) {throw $Failure}
    $ProbeState=[pscustomobject]@{opened=$false;value=$null}
    $OpenProbe={param($Ticket) [void](WorkflowAccessTicketTarget $Ticket);AssertWorkflowAccessIdentity $FullTarget $Target $Access $RootName;$ProbeState.value=& $Operation;$ProbeState.opened=$true}.GetNewClosure()
    try {
     $AccessTicketId=[string]$Failure.Data['WorkflowAccessTicket']
     $Outcome=& $Wait $AccessTicketId $OpenProbe
     if ((WorkflowAccessState (WorkflowAccessPaths $AccessTicketId) $AccessTicketId).decision -eq 'Denied') {$Outcome=[pscustomobject]@{status='denied'}}
    }
    catch {if ($ProbeState.value -is [IDisposable]) {$ProbeState.value.Dispose()};throw}
    if ($Outcome.status -eq 'access_restored' -and $ProbeState.opened) {return $ProbeState.value}
    if ($ProbeState.value -is [IDisposable]) {$ProbeState.value.Dispose()}
    if ($Outcome.status -notin @('access_restored','approved')) {
     $Failure.Data['WorkflowAccessDecision']=$Outcome.status
     throw $Failure
    }
    # One file operation after the wait; never replay its caller or a project action.
    try {AssertWorkflowAccessIdentity $FullTarget $Target $Access $RootName;return (& $Operation)}
    catch {
     $After=[IO.IOException]::new('The file is still inaccessible after the access wait. Reuse the same permission decision; inspect the exact failed operation.', $_.Exception)
     $After.Data['WorkflowAccessTicket']=$Failure.Data['WorkflowAccessTicket']
     $After.Data['WorkflowAccessDecision']=$Outcome.status
     throw $After
    }
   }
   if ($Attempt -eq 1) {Write-Warning ('File access denied: '+$Target+'; retrying the file open internally, up to '+$Policy.attempts+' attempts with '+$Policy.retry_seconds+' second pauses. Unchanged retries are silent.')}
   & $Sleep $Policy.retry_seconds
  }
 }
}
function OpenWorkflowFile([string]$Path,[IO.FileMode]$Mode,[IO.FileAccess]$Access,[IO.FileShare]$Share,[string]$Target='',[bool]$CreateMissing=$false,[Diagnostics.Stopwatch]$BusyWatch=$null,[int]$BusyTimeoutSeconds=300,[string]$RootName='project') {
 $AccessName=$Access.ToString()
 if (-not $Target) {
  $Base=FileRoot ([pscustomobject]@{root=$RootName}) ($AccessName -ne 'Read')
  $Target=[IO.Path]::GetRelativePath($Base.path,$Path).Replace('\','/')
 }
 $Resolved=WorkflowAccessTarget $Target $AccessName $RootName
 if ($Resolved -ine [IO.Path]::GetFullPath($Path)) {throw 'File access path differs from its declared root and target.'}
 $Notice=[pscustomobject]@{next_ms=0}
 $Open={
  while ($true) {
   try {
    if ($CreateMissing -or $Mode -in @([IO.FileMode]::Create,[IO.FileMode]::CreateNew,[IO.FileMode]::OpenOrCreate)) {[void][IO.Directory]::CreateDirectory((Split-Path -Parent $Path))}
    if ($CreateMissing -and -not [IO.File]::Exists($Path)) {
     try {$Created=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::ReadWrite);$Created.Dispose()}
     catch [IO.IOException] {if (-not [IO.File]::Exists($Path)) {throw}}
    }
    return [IO.File]::Open($Path,$Mode,$Access,$Share)
   } catch {
    $Cause=WorkflowAccessCause $_.Exception;$Code=$Cause.HResult -band 65535
    if ($null -ne $BusyWatch -and $Cause -is [IO.FileNotFoundException] -and $BusyWatch.Elapsed.TotalSeconds -lt $BusyTimeoutSeconds) {continue}
    if ($null -eq $BusyWatch -or $Cause -isnot [IO.IOException] -or $Code -notin @(32,33)) {throw}
    if ($BusyWatch.Elapsed.TotalSeconds -ge $BusyTimeoutSeconds) {throw ('Workflow lock busy: '+$Target+'; timed out; no action was started.')}
    $Remaining=[Math]::Max(1,[int]($BusyTimeoutSeconds*1000-$BusyWatch.ElapsedMilliseconds))
    if ($BusyWatch.ElapsedMilliseconds -ge $Notice.next_ms) {
     Write-Warning ('Workflow lock busy: '+$Target+'; waited '+[int]$BusyWatch.Elapsed.TotalSeconds+'/'+$BusyTimeoutSeconds+' seconds; no action was started.')
     $Notice.next_ms=$BusyWatch.ElapsedMilliseconds+300000
    }
    Start-Sleep -Milliseconds ([Math]::Min(1000,$Remaining))
   }
  }
 }.GetNewClosure()
 return (InvokeWorkflowFileAccess $Open $Target $AccessName -RootName $RootName)
}
function ReadWorkflowAccessTicket([string]$Id,[bool]$ResolveTarget=$true) {
 $Paths=WorkflowAccessPaths $Id
 if ($Paths.memory) {$Ticket=(WorkflowMemoryEntry $Id).ticket}
 else {$Ticket=[IO.File]::ReadAllText($Paths.ticket,$Utf8)|ConvertFrom-Json}
 if ($Ticket.schema_version -ne 1 -or $Ticket.chat_id -cne (CurrentChatId) -or $Ticket.id -cne $Id -or $Ticket.access -notin @('Read','ReadWrite','Write') -or $Ticket.probe_interval_seconds -ne 300) {throw 'Access ticket ownership or content differs.'}
 $RootName=[string](Field $Ticket 'root' 'project')
 if ($RootName -notmatch '^[a-z][a-z0-9_-]{0,39}$') {throw 'Invalid access ticket root name.'}
 if ($ResolveTarget) {[void](WorkflowAccessTicketTarget $Ticket)}
 [void](WorkflowAccessTime $Ticket.created_utc)
 return $Ticket
}
function SetWorkflowAccessDecision([string]$Id,[string]$Decision) {
 if ($Decision -notin @('Approved','Denied')) {throw 'Explicit Approved or Denied decision required.'}
 $Paths=WorkflowAccessPaths $Id
 if ($Paths.memory) {return (SetWorkflowMemoryDecision $Id $Decision)}
 # Denial only stops this chat's wait; it must work after the target scope is revoked.
 $Ticket=ReadWorkflowAccessTicket $Id ($Decision -ne 'Denied')
 if ([IO.File]::Exists($Paths.result)) {throw 'Access wait already finished; inspect its result.'}
 $Data=[ordered]@{schema_version=1;chat_id=CurrentChatId;id=$Id;decision=$Decision;utc=[DateTime]::UtcNow.ToString('o');scope='Acknowledges explicit user/client decision; this record grants no OS or sandbox privileges'}
 WriteWorkflowAccessRecord $Paths.decision $Data
 return [pscustomobject]$Data
}
function TestWorkflowAccessTarget($Ticket) {
 $File=WorkflowAccessTicketTarget $Ticket
 $Access=[IO.FileAccess]::Read
 if ($Ticket.access -eq 'ReadWrite') {$Access=[IO.FileAccess]::ReadWrite}
 elseif ($Ticket.access -eq 'Write') {$Access=[IO.FileAccess]::Write}
 # Open existing file only: do not create, truncate, delete, repair or change ACLs.
 $Handle=[IO.File]::Open($File,[IO.FileMode]::Open,$Access,[IO.FileShare]::ReadWrite)
 $Handle.Dispose()
}
# Notifications use the warning stream, preserving callers' return values.
function WriteWorkflowAccessUpdate($Ticket,$Current,[string]$Event,[string]$Status,[int]$Probes,$Next,[string]$ProbeResult,[string]$Reason) {
 $Update=[ordered]@{
  schema_version=1;chat_id=CurrentChatId;id=$Ticket.id;event=$Event;status=$Status
  root=[string](Field $Ticket 'root' 'project');target=$Ticket.target;access=$Ticket.access
  utc=$Current.ToString('o');waited_seconds=[Math]::Max(0,[int][Math]::Floor(($Current-(WorkflowAccessTime $Ticket.created_utc)).TotalSeconds))
  probes_this_process=$Probes;last_probe_result=$ProbeResult;reason=$Reason
  next_probe_utc=$(if ($Status -eq 'pending') {$Next.ToString('o')} else {$null})
  action_replayed=$false
 }
 Write-Warning ('WORKFLOW_ACCESS_UPDATE '+($Update|ConvertTo-Json -Depth 4 -Compress))
}
function WaitWorkflowAccess([string]$Id,[scriptblock]$Now={ [DateTimeOffset]::UtcNow },[scriptblock]$Sleep={param($Seconds) Start-Sleep -Seconds $Seconds},[scriptblock]$Probe={param($Ticket) TestWorkflowAccessTarget $Ticket}) {
 # Ownership is enough to observe a refusal. Every actual probe revalidates its target.
 $Ticket=ReadWorkflowAccessTicket $Id $false;$Paths=WorkflowAccessPaths $Id;$Policy=WorkflowAccessPolicy
 $Next=(WorkflowAccessTime $Ticket.created_utc).AddSeconds($Policy.approval_probe_seconds)
 $Initial=WorkflowAccessState $Paths $Id
 if ($null -ne $Initial.next) {$Next=$Initial.next}
 $Probes=0;$WaitObserved=$false
 while ($true) {
  $State=WorkflowAccessState $Paths $Id
  if ($null -ne $State.result) {
   $Finished=$State.result
   if ($Finished.chat_id -cne (CurrentChatId) -or $Finished.id -cne $Id -or $Finished.status -notin @('access_restored','approved','denied','error')) {throw 'Access result ownership or status differs.'}
   return $Finished
  }
  $Current=& $Now;$Status='';$Verified=$false;$Message='';$ProbeResult='not_probed'
  if ($State.decision -eq 'Denied') {$Status='denied'}
  elseif ($State.decision -eq 'Approved') {$Status='approved'}
  elseif ($Current -ge $Next) {
   $Probes++
   try {& $Probe $Ticket;$Status='access_restored';$Verified=$true;$ProbeResult='access_restored'}
   catch {
    $Cause=WorkflowAccessCause $_.Exception
    $Message=$Cause.Message
    $ProbeResult=if (WorkflowAccessDenied $_.Exception) {'access_denied'} else {'busy'}
    if (-not (WorkflowAccessDenied $_.Exception) -and -not ($Cause -is [IO.IOException] -and ($Cause.HResult -band 65535) -in @(32,33))) {$Status='error';$Message=$Cause.Message}
   }
   # A refusal received while Probe was running outranks a successful open.
   $AfterProbe=WorkflowAccessState $Paths $Id
   if ($AfterProbe.decision -eq 'Denied') {$Status='denied';$Verified=$false;$ProbeResult='denied';$Message='Denied received during the access probe.'}
   if (-not $Status) {
    $Next=$Current.AddSeconds($Policy.approval_probe_seconds)
    if ($Paths.memory) {(WorkflowMemoryEntry $Id).next=$Next}
    else {WriteWorkflowAccessRecord $Paths.progress ([ordered]@{chat_id=CurrentChatId;id=$Id;last_probe_utc=$Current.ToString('o');next_probe_utc=$Next.ToString('o');status='pending';probes_this_process=$Probes;last_probe_result=$ProbeResult;reason=$Message}) $false}
    WriteWorkflowAccessUpdate $Ticket $Current 'summary' 'pending' $Probes $Next $ProbeResult $Message
   }
  }
  if ($Status) {
   $Result=[ordered]@{schema_version=1;chat_id=CurrentChatId;id=$Id;status=$Status;exit_code=$(if ($Status -in @('access_restored','approved')) {0} else {2});access_verified=$Verified;target=$Ticket.target;access=$Ticket.access;probes_this_process=$Probes;utc=$Current.ToString('o');message=$Message;action_started=$false;action_replayed=$false}
   if ($Status -eq 'approved') {$Result.message='Decision received. Perform only the approved file operation through the client permission mechanism; access has not been verified here.'}
   if ($Paths.memory) {
    $Entry=WorkflowMemoryEntry $Id;$Entry.result=[pscustomobject]$Result
    $Entry.approved.Dispose();$Entry.denied.Dispose()
   } else {WriteWorkflowAccessRecord $Paths.result $Result}
   if ($WaitObserved) {WriteWorkflowAccessUpdate $Ticket $Current 'state_change' $Status $Probes $Next $ProbeResult $Result.message}
   return [pscustomobject]$Result
  }
  $WaitObserved=$true
  & $Sleep $Policy.decision_poll_seconds
 }
}
# Callers read log content through the same initial open / retry / wait cycle.
function ReadWorkflowText([string]$Path,[Text.Encoding]$Encoding=$Utf8,[string]$RootName='project') {
 $Handle=OpenWorkflowFile $Path ([IO.FileMode]::Open) ([IO.FileAccess]::Read) ([IO.FileShare]::ReadWrite) -RootName $RootName
 $Reader=$null
 try {
  $Reader=[IO.StreamReader]::new($Handle,$Encoding,$true)
  return $Reader.ReadToEnd()
 } finally {if ($null -ne $Reader) {$Reader.Dispose()} else {$Handle.Dispose()}}
}
# When all private metadata directories are denied, wait in memory.
# Named events carry a decision only; they never grant access to the requested file.
function WorkflowMemoryStore {
 $Existing=Get-Variable -Name WorkflowAccessMemory -Scope Script -ErrorAction SilentlyContinue
 if ($null -eq $Existing) {$script:WorkflowAccessMemory=@{}}
 return $script:WorkflowAccessMemory
}
function WorkflowMemoryName([string]$Id,[string]$Decision) {
 if ($Id -notmatch '^[a-f0-9]{32}-m$' -or $Decision -notin @('Approved','Denied')) {throw 'Invalid memory access signal.'}
 $Scope=$ProjectRoot.ToUpperInvariant()+'|'+(CurrentChatId)
 $Hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Utf8.GetBytes($Scope))).Substring(0,24)
 return ('Local\CodexAccess-'+$Hash+'-'+$Id+'-'+$Decision)
}
function WorkflowMemoryEntry([string]$Id) {
 $Map=WorkflowMemoryStore
 if (-not $Map.ContainsKey($Id)) {throw 'Memory access wait is only available in its original active process.'}
 $Entry=$Map[$Id]
 if ($Entry.ticket.chat_id -cne (CurrentChatId)) {throw 'Memory access owner differs.'}
 return $Entry
}
function NewWorkflowMemoryTicket($Data,[string]$Id) {
 $Data.id=$Id;$Approved=$null;$Denied=$null
 try {
  $Approved=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::ManualReset,(WorkflowMemoryName $Id 'Approved'))
  $Denied=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::ManualReset,(WorkflowMemoryName $Id 'Denied'))
  $Map=WorkflowMemoryStore
  $Map[$Id]=[pscustomobject]@{ticket=[pscustomobject]$Data;approved=$Approved;denied=$Denied;result=$null;next=$null}
 } catch {if ($null -ne $Approved) {$Approved.Dispose()};if ($null -ne $Denied) {$Denied.Dispose()};throw}
 Write-Warning ('WORKFLOW_ACCESS_MEMORY_WAIT id='+$Id+'; all metadata writes denied; decision signals and ordinary probes remain active.')
 Write-Warning ('WORKFLOW_ACCESS_APPROVAL_REQUIRED '+($Data|ConvertTo-Json -Compress))
 return [pscustomobject]$Data
}
function SetWorkflowMemoryDecision([string]$Id,[string]$Decision) {
 $Handle=[Threading.EventWaitHandle]::OpenExisting((WorkflowMemoryName $Id $Decision))
 try {[void]$Handle.Set()} finally {$Handle.Dispose()}
 return [pscustomobject]@{schema_version=1;chat_id=CurrentChatId;id=$Id;decision=$Decision;utc=[DateTime]::UtcNow.ToString('o');scope='Decision signal only; no filesystem privileges or action execution'}
}
function WorkflowAccessState($Paths,[string]$Id) {
 if ($Paths.memory) {
  $Entry=WorkflowMemoryEntry $Id;$Decision='Pending'
  if ($null -eq $Entry.result) {
   if ($Entry.denied.WaitOne(0)) {$Decision='Denied'}
   elseif ($Entry.approved.WaitOne(0)) {$Decision='Approved'}
  }
  return [pscustomobject]@{result=$Entry.result;decision=$Decision;next=$Entry.next}
 }
 $Result=$null;$Decision='Pending';$Next=$null
 if ([IO.File]::Exists($Paths.result)) {$Result=[IO.File]::ReadAllText($Paths.result,$Utf8)|ConvertFrom-Json}
 if ([IO.File]::Exists($Paths.decision)) {
  $Reply=[IO.File]::ReadAllText($Paths.decision,$Utf8)|ConvertFrom-Json
  if ($Reply.chat_id -cne (CurrentChatId) -or $Reply.id -cne $Id -or $Reply.decision -notin @('Approved','Denied')) {throw 'Access decision ownership or value differs.'}
  $Decision=$Reply.decision
 }
 if ([IO.File]::Exists($Paths.progress)) {
  $Progress=[IO.File]::ReadAllText($Paths.progress,$Utf8)|ConvertFrom-Json
  if ($Progress.chat_id -cne (CurrentChatId) -or $Progress.id -cne $Id) {throw 'Access progress ownership differs.'}
  $Next=WorkflowAccessTime $Progress.next_probe_utc
 }
 return [pscustomobject]@{result=$Result;decision=$Decision;next=$Next}
}

