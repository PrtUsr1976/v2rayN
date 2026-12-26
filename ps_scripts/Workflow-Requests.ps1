# Durable request identities: registration is short; execution owns actual resources.
function WorkflowRequestId([string]$Value) {
  if ($Value -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,119}$' -or $Value -match '[.]$') { throw 'A unique request ID without a trailing dot is required.' }
  return $Value.ToLowerInvariant()
}
function WorkflowRequestPath([string]$Id,[string]$Leaf) {
  $Key=WorkflowRequestId $Id
  if ($Leaf -notin @('request.json','registration.json','claim.json','result.json','log.txt')) { throw 'Invalid request journal entry.' }
  return (WorkflowPath ('requests/'+(CurrentChatId)+'/'+$Key+'/'+$Leaf))
}
function NewWorkflowRecord([string]$Relative,[string]$Text) {
  $File=ProjectPath $Relative
  # Parent directory and opening are owned by OpenWorkflowFile.
  $Stream=OpenWorkflowFile $File ([IO.FileMode]::CreateNew) ([IO.FileAccess]::Write) ([IO.FileShare]::Read) $Relative
  try { $Bytes=$Utf8.GetBytes($Text);$Stream.Write($Bytes,0,$Bytes.Length);$Stream.Flush($true) } finally { $Stream.Dispose() }
}
function WorkflowRequestData([string]$Json) {
  if (-not $Json.Trim() -or $Json.IndexOf([char]0) -ge 0 -or $Utf8.GetByteCount($Json) -gt 32MB) { throw 'A complete UTF-8 JSON object up to 32 MiB is required.' }
  $Data=ConvertFrom-Json -InputObject $Json -Depth 100 -NoEnumerate
  if ([string](Field $Data 'chat_id' '') -cne (CurrentChatId)) { throw 'Request chat_id mismatch.' }
  [void](WorkflowRequestId ([string](Field $Data 'id' '')))
  if ([string](Field $Data 'action' '') -notmatch '^[A-Za-z][A-Za-z0-9_]{0,79}$') { throw 'A valid action is required.' }
  return $Data
}
function AssertWorkflowSlotFree {
  $Previous=WorkflowServiceJsonState (ChatTempPath 'command.json')
  if ($Previous.state -ne 'valid') { throw 'Initialize or explicitly repair this chat service JSON first.' }
  $Old=$Previous.data;$OldId=[string](Field $Old 'id' '')
  # Only initial/recovery neutral requests are replaceable without execution.
  if ([string](Field $Old 'action' '') -eq 'ChatReady' -and $OldId -match '^(init|recovery)-') { return }
  $ReceiptPath=ProjectPath (WorkflowRequestPath $OldId 'result.json')
  if ([IO.File]::Exists($ReceiptPath)) { return }
  $ClaimPath=ProjectPath (WorkflowRequestPath $OldId 'claim.json')
  if ([IO.File]::Exists($ClaimPath)) { throw ('Default request '+$OldId+' is claimed or running; it will not be overwritten. Use -QueueRequest for an independent request.') }
  $Registration=ProjectPath (WorkflowRequestPath $OldId 'registration.json')
  if (-not [IO.File]::Exists($Registration)) {
    $Last=WorkflowServiceJsonState (ChatTempPath 'result.json')
    if ($Last.state -eq 'valid' -and [string](Field $Last.data 'id' '') -ceq $OldId -and [string](Field $Last.data 'status' '') -in @('ok','error')) { return }
  }
  throw ('Default request '+$OldId+' is pending; it will not be overwritten. Execute it or use -QueueRequest.')
}
function RegisterWorkflowRequest([string]$Json,[bool]$Queued) {
  $Json=$Json.Trim();$Data=WorkflowRequestData $Json;$Id=[string]$Data.id
  if (-not $Queued) { AssertWorkflowSlotFree }
  $Relative=WorkflowRequestPath $Id 'request.json'
  $Digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Utf8.GetBytes($Json)))
  # CreateNew reserves the case-insensitive identity permanently, including failed requests.
  NewWorkflowRecord $Relative $Json
  $Registration=[ordered]@{chat_id=CurrentChatId;id=$Id;action=[string]$Data.action;sha256=$Digest;mode=$(if ($Queued) {'parallel'} else {'serial'});utc=[DateTime]::UtcNow.ToString('o')}
  NewWorkflowRecord (WorkflowRequestPath $Id 'registration.json') ($Registration|ConvertTo-Json -Compress)
  if (-not $Queued) { [void](SaveChatRequest $Json) }
  return [pscustomobject]@{chat_id=CurrentChatId;id=$Id;action=[string]$Data.action;status='staged';mode=$Registration.mode;request=$Relative;result=(WorkflowRequestPath $Id 'result.json');sha256=$Digest}
}
function ClaimWorkflowRequest([string]$ExplicitId) {
  if ($ExplicitId) {
    $RequestFile=ProjectPath (WorkflowRequestPath $ExplicitId 'request.json')
    $Json=[IO.File]::ReadAllText($RequestFile,$Utf8)
  } else { $Json=[IO.File]::ReadAllText((ProjectPath (ChatTempPath 'command.json')),$Utf8).Trim() }
  $Data=WorkflowRequestData $Json;$Id=[string]$Data.id
  if ($ExplicitId -and (WorkflowRequestId $ExplicitId) -cne (WorkflowRequestId $Id)) { throw 'Request journal ID mismatch.' }
  $Relative=WorkflowRequestPath $Id 'request.json'
  $File=ProjectPath $Relative
  $RegistrationFile=ProjectPath (WorkflowRequestPath $Id 'registration.json')
  if (-not [IO.File]::Exists($File)) {
    # One-time adoption of a pre-upgrade command; never adopt a known finished command.
    $Last=WorkflowServiceJsonState (ChatTempPath 'result.json')
    if ($Last.state -eq 'valid' -and [string](Field $Last.data 'id' '') -ceq $Id -and [string](Field $Last.data 'status' '') -in @('ok','error')) { throw 'Legacy request already finished; stage a new unique ID.' }
    NewWorkflowRecord $Relative $Json
    $Digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Utf8.GetBytes($Json)))
    NewWorkflowRecord (WorkflowRequestPath $Id 'registration.json') ([ordered]@{chat_id=CurrentChatId;id=$Id;action=[string]$Data.action;sha256=$Digest;mode='serial';utc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json -Compress)
  }
  $Registered=[IO.File]::ReadAllText($RegistrationFile,$Utf8)|ConvertFrom-Json
  $Actual=[IO.File]::ReadAllText($File,$Utf8)
  $Digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Utf8.GetBytes($Actual)))
  if ($Registered.chat_id -cne (CurrentChatId) -or $Registered.id -cne $Id -or $Registered.sha256 -cne $Digest -or $Actual -cne $Json) { throw 'Immutable request content or registration differs; refusing execution.' }
  $Claim=WorkflowRequestPath $Id 'claim.json'
  if ([IO.File]::Exists((ProjectPath $Claim))) { throw ('Request '+$Id+' was already claimed; inspect its result. It will not run again, including after a crash.') }
  NewWorkflowRecord $Claim ([ordered]@{chat_id=CurrentChatId;id=$Id;action=[string]$Data.action;pid=$PID;utc=[DateTime]::UtcNow.ToString('o');state='claimed';sha256=$Digest}|ConvertTo-Json -Compress)
  return [pscustomobject]@{request=$Data;mode=[string]$Registered.mode;sha256=$Digest;result=(WorkflowRequestPath $Id 'result.json')}
}
function CompleteWorkflowRequest($Result,[string]$LogText) {
  NewWorkflowRecord (WorkflowRequestPath ([string]$Result.id) 'log.txt') $LogText
  NewWorkflowRecord (WorkflowRequestPath ([string]$Result.id) 'result.json') ($Result|ConvertTo-Json -Depth 10)
}
