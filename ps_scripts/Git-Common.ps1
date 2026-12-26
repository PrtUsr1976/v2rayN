. (Join-Path $PSScriptRoot 'Project-Common.ps1')
# Выполняет только аргументы, сформированные ограниченными Git actions.
function GitResult([string[]]$Arguments,[int[]]$Allowed=@(0),[switch]$RawStdout) {
  $Git=(Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
  $Timeout=if ($Arguments[0] -in @('push','fetch','ls-remote')) { 600 } else { 60 }
  return (CaptureTool $Git (@('--literal-pathspecs','-c','core.quotepath=false','-c','core.autocrlf=false')+$Arguments) $ProjectRoot 'git' @{GIT_TERMINAL_PROMPT='0';GCM_INTERACTIVE='never'} $Allowed $Timeout -RawStdout:$RawStdout)
}
# Проверяет, что Git действительно относится к корню нового проекта.
function AssertGitRoot {
  $Top=(GitResult @('rev-parse','--show-toplevel')).stdout.Trim()
  if ([IO.Path]::GetFullPath($Top) -ine $ProjectRoot) { throw 'Unexpected Git root.' }
}
# Проверяет выбранные файлы на секреты, временные данные и вложенные Git.
function GitPaths($Request) {
  $Paths=@(Field $Request 'paths' @())
  foreach ($Path in $Paths) {
    $Full=ProjectPath $Path
    if ($Full -eq $ProjectRoot -or (-not (GitFileAllowed $Path))) { throw 'Explicit non-secret source file paths required.' }
    if (Test-Path -LiteralPath $Full -PathType Container) { throw 'Git paths must name files; directories may contain nested repos/secrets.' }
  }
  return $Paths
}

# Adapted from sporttabs: batch every path-list operation, with quoting overhead.
function GitPathBatches([string[]]$Prefix,[string[]]$Selected,[int[]]$Allowed=@(0)) {
  $BaseCost=NativeArgumentCost (@('git.exe','--literal-pathspecs','-c','core.quotepath=false','-c','core.autocrlf=false')+$Prefix+@('--'))
  if ($BaseCost -ge 12000) { throw 'Git fixed arguments exceed the batch budget.' }
  if (-not $Selected.Count) { Write-Output (GitResult ($Prefix+@('--')) $Allowed).stdout;return }
  $Batch=[Collections.Generic.List[string]]::new();$Length=$BaseCost
  foreach ($Path in $Selected) {
    $Cost=NativeArgumentCost @($Path)
    if ($BaseCost+$Cost -gt 12000) { throw 'One Git path exceeds the safe argument budget.' }
    if ($Batch.Count -and $Length+$Cost -gt 12000) {
      Write-Output (GitResult ($Prefix+@('--')+$Batch.ToArray()) $Allowed).stdout
      $Batch.Clear();$Length=$BaseCost
    }
    $Batch.Add($Path);$Length+=$Cost
  }
  if ($Batch.Count) { Write-Output (GitResult ($Prefix+@('--')+$Batch.ToArray()) $Allowed).stdout }
}

# Template temp assets require explicit staging through runtime ignore rules.
function GitTemplateReadme([string]$Path) {
  return (TemplateTempAssetPath $Path)
}
function GitFileAllowed([string]$Path) {
  if (LocalDataPath $Path) { return $false }
  return (-not (ExcludedProjectFile $Path))
}
function GitStagePaths([string[]]$Paths) {
  foreach ($Path in $Paths) { if (-not (GitFileAllowed $Path)) { throw 'Excluded Git path cannot be staged.' } }
  $Ordinary=@($Paths|Where-Object {-not (GitTemplateReadme $_)})
  $Structural=@($Paths|Where-Object {GitTemplateReadme $_})
  if ($Ordinary.Count) { GitPathBatches @('add') $Ordinary }
  if ($Structural.Count) { GitPathBatches @('add','--force') $Structural }
}
