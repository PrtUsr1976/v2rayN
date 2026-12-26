. (Join-Path $PSScriptRoot 'Project-Common.ps1')
& (Join-Path $PSScriptRoot 'Test-ProjectLayout.ps1')
$Manifest=[IO.File]::ReadAllText((ProjectPath 'TEMPLATE_MANIFEST.json')) | ConvertFrom-Json
$Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json')) | ConvertFrom-Json
if ($Layout.paths.temp_dir -ne 'temp_fldr') { throw 'temp_dir contract violated.' }
$Failures=[Collections.Generic.List[string]]::new()
$LinkCount=0
$PsCount=0
$JsonCount=0
$JsonExampleCount=0
$MarkdownCount=0
$RunnerText=[IO.File]::ReadAllText((ProjectPath 'ps_scripts/Invoke-CodexWorkflow.ps1'),$Utf8)
$ExtraActions=ProjectPath 'ps_scripts/Project-Actions.ps1'
$RunnerTexts=@($RunnerText)
if (Test-Path -LiteralPath $ExtraActions) { $RunnerTexts+=[IO.File]::ReadAllText($ExtraActions,$Utf8) }
$ActionNames=[Collections.Generic.List[string]]::new()
foreach ($Body in $RunnerTexts) {
  $ActionTokens=$null;$ActionErrors=$null
  $Tree=[Management.Automation.Language.Parser]::ParseInput($Body,[ref]$ActionTokens,[ref]$ActionErrors)
  if ($ActionErrors.Count) { throw 'Runner/action-extension syntax is invalid.' }
  foreach ($Switch in $Tree.FindAll({param($Node) $Node -is [Management.Automation.Language.SwitchStatementAst] -and $Node.Condition.Extent.Text -ieq '$Action'},$true)) {
    foreach ($Clause in $Switch.Clauses) {
      if ($Clause.Item1 -isnot [Management.Automation.Language.StringConstantExpressionAst]) { throw 'Action names must be string literals.' }
      $ActionNames.Add([string]$Clause.Item1.Value)
    }
  }
}
$Actions=@($ActionNames.ToArray()|Sort-Object -Unique)
foreach ($Entry in @($Manifest.files)) {
  $File=ProjectPath ([string]$Entry.path)
  if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { $Failures.Add('Missing: '+$Entry.path); continue }
  if ($Entry.encoding -eq 'Binary') { continue }
  $Bytes=[IO.File]::ReadAllBytes($File)
  if (-not (Field $Entry 'source_copy' $false) -and $Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) { $Failures.Add('BOM: '+$Entry.path) }
  $Text=(TextEncoding ([string]$Entry.encoding)).GetString($Bytes)
  if (-not (Field $Entry 'source_copy' $false) -and $Entry.eol -eq 'CRLF' -and $Text -match '(?<!\r)\n|\r(?!\n)') { $Failures.Add('Line endings: '+$Entry.path) }
  if (-not (Field $Entry 'source_copy' $false) -and $Entry.path -match '\.(c|h|pas|dpr|kt|kts)$' -and $Text.Contains([string][char]9)) { $Failures.Add('TAB: '+$Entry.path) }
  if ($Entry.path -match '\.ps1$') {
    $Tokens=$null;$Errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($File,[ref]$Tokens,[ref]$Errors)
    foreach ($ErrorItem in $Errors) { $Failures.Add($Entry.path+': '+$ErrorItem.Message) }
    $PsCount++
  }
  if ($Entry.path -match '\.json$') { try { $null=$Text|ConvertFrom-Json;$JsonCount++ } catch { $Failures.Add('JSON: '+$Entry.path) } }
  if ($Entry.path -match '\.(xml|dproj|uvprojx)(\.in)?$') { try { $null=[xml]$Text } catch { $Failures.Add('XML: '+$Entry.path) } }
  if ($Entry.path -match '\.md$') {
    $MarkdownCount++
    if (Field $Entry 'reference_only' $false) { continue }
    if (([regex]::Matches($Text,'(?m)^```').Count % 2) -ne 0) { $Failures.Add('Code fences: '+$Entry.path) }
    foreach ($Example in [regex]::Matches($Text,'(?ms)^```json\r?\n(.*?)^```\s*$')) {
      try {
        $Payload=$Example.Groups[1].Value|ConvertFrom-Json
        $JsonExampleCount++
        $Action=Field $Payload 'action' ''
        if ($Action -and ($Action -notin $Actions -or -not (Field $Payload 'id' ''))) { $Failures.Add('Runner example: '+$Entry.path) }
      } catch { $Failures.Add('JSON example: '+$Entry.path) }
    }
    foreach ($Link in [regex]::Matches(([regex]::Replace($Text,'(?ms)^```[^\r\n]*\r?\n.*?^```[ \t]*\r?$','')),'(?<!!)\[[^\]\r\n]+\]\(([^)\r\n]+)\)')) {
      $Target=$Link.Groups[1].Value.Trim('<','>')
      if ($Target -match '^(https?://|mailto:|#)') { continue }
      $Target=($Target -split '#',2)[0]
      $Resolved=[IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $File) $Target))
      if (-not $Resolved.StartsWith($ProjectRoot+'\',[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $Resolved)) { $Failures.Add('Broken link: '+$Entry.path+' -> '+$Target) }
      $LinkCount++
    }
  }
}
# Проверяет размещение документов и единственную общую папку скриптов.
if (-not (Test-Path -LiteralPath (ProjectPath 'project_rules/DOCUMENTATION_LAYOUT.md'))) { $Failures.Add('Missing documentation layout policy.') }
foreach ($entry in @($Manifest.files)) {
  if ($entry.path -match '^project_items/.+/ps_scripts/' -and -not (Field $entry 'reference_only' $false) -and $entry.path -notmatch '/assets/base/.+\.in$') { $Failures.Add('Nested common scripts: '+$entry.path) }
  if ($entry.path -match '^project_rules/IMPLEMENTATION_(CHECKLIST|PLAN)\.md$') { $Failures.Add('Component implementation plan is stored among common rules.') }
}
foreach ($name in @('delphi','android','fw_esp','fw_keil','requirements','docs')) {
  $value=[string](Field $Layout.paths $name '')
  if ($value -and $value -notmatch '^project_items/') { $Failures.Add('Component path is outside project_items: '+$name) }
}
$Catalog=[IO.File]::ReadAllText((ProjectPath 'ps_scripts/README.md'),$Utf8)
$Documented=@([regex]::Matches($Catalog,'(?m)^\| ([A-Za-z0-9_]+) \|')|ForEach-Object { $_.Groups[1].Value }|Where-Object { $_ -ne 'Action' })
if (@(Compare-Object $Actions $Documented).Count) { $Failures.Add('Runner action catalog differs from implementation.') }
$Result=[ordered]@{files=@($Manifest.files).Count;psScripts=$PsCount;jsonFiles=$JsonCount;jsonExamples=$JsonExampleCount;markdownFiles=$MarkdownCount;runnerActions=$Actions.Count;links=$LinkCount;failures=@($Failures.ToArray());compilation='not performed'}
SaveText (SessionTempPath 'project_check.json') ($Result|ConvertTo-Json -Depth 5)
Write-Output ($Result|ConvertTo-Json -Compress -Depth 5)
if ($Failures.Count) { throw 'Static project check failed.' }
