param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
foreach ($Forbidden in @('executable','arguments','environment','working_directory','timeout_seconds')) {
  if ($null -ne $Request.PSObject.Properties[$Forbidden]) { throw 'Select a configured tool and its named parameters.' }
}
$Name=[string](Field $Request 'tool' '')
if ($Name -notmatch '^[a-z][a-z0-9_-]{0,39}$') { throw 'A configured tool name is required.' }
$Profile=Field (Field (ToolkitProfile 'external_programs') 'tools') $Name
if ($null -eq $Profile -or -not (Field $Profile 'ready' $false)) { throw ('External tool is not configured: '+$Name) }
$Exe=ToolPath (LocalTools) ([string](Field $Profile 'executable_key' ''))
$Definitions=Field $Profile 'parameters' ([pscustomobject]@{})
$Values=Field $Request 'parameters' ([pscustomobject]@{})
foreach ($Property in $Values.PSObject.Properties) {
  if ($null -eq $Definitions.PSObject.Properties[$Property.Name]) { throw ('Unknown tool parameter: '+$Property.Name) }
}
$Resolved=@{}
foreach ($Property in $Definitions.PSObject.Properties) {
  $Key=$Property.Name;$Spec=$Property.Value
  if ($Key -notmatch '^[a-z][a-z0-9_]{0,39}$') { throw 'Invalid configured tool parameter name.' }
  $Entry=$Values.PSObject.Properties[$Key]
  if ($null -ne $Entry) { $Value=[string]$Entry.Value }
  elseif ($null -ne $Spec.PSObject.Properties['default']) { $Value=[string]$Spec.default }
  else { throw ('Missing tool parameter: '+$Key) }
  if ($Value.Length -gt 4096 -or $Value -match '[\x00\r\n]') { throw 'Tool parameter is too long or contains control characters.' }
  $Kind=[string](Field $Spec 'kind' '')
  switch ($Kind) {
    { $_ -in @('file','directory','output') } {
      $Scope=[pscustomobject]@{root=[string](Field $Spec 'root' 'project')}
      $Value=ActionFilePath $Scope $Value ($Kind -eq 'output')
      if ($Kind -eq 'file' -and -not (Test-Path -LiteralPath $Value -PathType Leaf)) { throw ('Tool input is missing: '+$Key) }
      if ($Kind -eq 'directory' -and -not (Test-Path -LiteralPath $Value -PathType Container)) { throw ('Tool directory is missing: '+$Key) }
      if ($Kind -eq 'output' -and -not (Test-Path -LiteralPath (Split-Path -Parent $Value) -PathType Container)) { throw ('Tool output directory is missing: '+$Key) }
      $Extensions=@(Field $Spec 'extensions' @())
      if ($Extensions.Count -and [IO.Path]::GetExtension($Value) -notin $Extensions) { throw ('Tool file extension is not allowed: '+$Key) }
      break
    }
    'enum' {
      if ($Value -cnotin @(Field $Spec 'values' @())) { throw ('Tool value is not allowed: '+$Key) }
      break
    }
    'text' {
      $Pattern=[string](Field $Spec 'pattern' '')
      if (-not $Pattern -or -not [regex]::IsMatch($Value,('\A(?:'+$Pattern+')\z'),[Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromSeconds(2))) { throw ('Tool value does not match its configured format: '+$Key) }
      break
    }
    default { throw ('Unsupported configured tool parameter kind: '+$Kind) }
  }
  $Resolved[$Key]=$Value
}
$Arguments=[Collections.Generic.List[string]]::new()
foreach ($Template in @(Field $Profile 'arguments' @())) {
  $Argument=[string]$Template
  $Matches=[regex]::Matches($Argument,'\{([a-z][a-z0-9_]*)\}')
  foreach ($Match in $Matches) {
    $Key=$Match.Groups[1].Value
    if (-not $Resolved.ContainsKey($Key)) { throw ('Unknown argument placeholder: '+$Key) }
  }
  $Argument=[regex]::Replace($Argument,'\{([a-z][a-z0-9_]*)\}',[Text.RegularExpressions.MatchEvaluator]{param($Match);return $Resolved[$Match.Groups[1].Value]})
  $Arguments.Add($Argument)
}
$Working=[string](Field $Profile 'working_directory' '')
if ($Working) {
  $Working=ActionFilePath ([pscustomobject]@{root=[string](Field $Profile 'working_root' 'project')}) $Working $true
  if (-not (Test-Path -LiteralPath $Working -PathType Container)) { throw 'Configured tool working directory is missing.' }
} else {
  $Working=ProjectPath (SessionTempPath ('scratch/tools/'+$Name))
  [void][IO.Directory]::CreateDirectory($Working)
}
$Timeout=[int](Field $Profile 'timeout_seconds' 600)
if ($Timeout -lt 1 -or $Timeout -gt 3600) { throw 'Configured tool timeout must be between 1 and 3600 seconds.' }
$Allowed=@(Field $Profile 'allowed_exit_codes' @(0))
if (-not $Allowed.Count) { throw 'Configure at least one successful tool exit code.' }
$Label='external-'+$Name+'-'+[Guid]::NewGuid().ToString('N')
$Result=CaptureTool $Exe $Arguments.ToArray() $Working $Label @{} $Allowed $Timeout ([string](Field $Profile 'stdout_encoding' 'Utf8'))
Write-Output ($Result.stdout+$Result.stderr)
[pscustomobject]@{tool=$Name;exit_code=$Result.code;log=SessionTempPath ('logs/'+$Label+'.log')}|ConvertTo-Json -Compress
