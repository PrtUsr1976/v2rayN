param($Request)
. (Join-Path $PSScriptRoot 'Git-Common.ps1')
AssertGitRoot
$Paths=@(Field $Request 'paths' @())
if (-not $Paths.Count -or @($Paths|Sort-Object -Unique).Count -ne $Paths.Count) { throw 'Distinct exact file paths are required.' }
$Tracked=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($Path in (GitResult @('ls-files','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)) { [void]$Tracked.Add($Path) }
$Before=@{}
foreach ($Path in $Paths) {
  $Full=ProjectPath ([string]$Path)
  if (-not $Tracked.Contains($Path) -or -not (Test-Path -LiteralPath $Full -PathType Leaf)) { throw 'Only existing tracked files may be untracked.' }
  $Before[$Path]=(Get-FileHash -LiteralPath $Full -Algorithm SHA256).Hash
}
$Staged=(GitResult @('diff','--cached','--name-only','-z')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
$AllowedStaged=@(GitPaths ([pscustomobject]@{paths=@(Field $Request 'allowed_staged_paths' @())}))
$Selected=@($Paths)+@($AllowedStaged)
if (@($Staged|Where-Object { $_ -notin $Selected }).Count) { throw 'Other staged changes exist; review them before index removal.' }
GitPathBatches @('rm','--cached') $Paths
foreach ($Path in $Paths) {
  if ((Get-FileHash -LiteralPath (ProjectPath $Path) -Algorithm SHA256).Hash -cne $Before[$Path]) { throw 'Working file changed during index removal.' }
}
Write-Output ('FILES_UNTRACKED_WORKING_BYTES_PRESERVED '+$Paths.Count)
