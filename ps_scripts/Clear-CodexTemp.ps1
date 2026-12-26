param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$TempRoot=ProjectPath 'temp_fldr'
$SessionPrefix=(CurrentChatId)+'.'
$Targets=@($Request.paths)
if (-not $Targets.Count) { throw 'Explicit temp paths required.' }
$Files=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$Directories=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($Path in $Targets) {
  $Full=ProjectPath $Path
  if ($Full -ine $TempRoot -and -not $Full.StartsWith($TempRoot+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Protected temp path.' }
  if ($Full -ieq $TempRoot -or -not ([IO.Path]::GetRelativePath($TempRoot,$Full)).StartsWith($SessionPrefix,[StringComparison]::Ordinal)) { throw 'ClearTemp only accepts directories owned by this chat.' }
  if ((WorkflowLockFile $Full) -or (ProtectedTempFile $Path)) { throw 'Protected service file.' }
  if (-not (Test-Path -LiteralPath $Full -PathType Container)) { throw 'Temp directory required.' }
  # Всё дерево проверяется до удаления; ссылки запрещены и в дочерних каталогах.
  $Pending=[Collections.Generic.Stack[string]]::new();$Pending.Push($Full)
  while ($Pending.Count) {
    $Item=Get-Item -LiteralPath $Pending.Pop() -Force
    if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in temp target.' }
    if ($Item.PSIsContainer) {
      [void]$Directories.Add($Item.FullName)
      foreach ($Child in Get-ChildItem -LiteralPath $Item.FullName -Force) { $Pending.Push($Child.FullName) }
    } elseif (-not (ProtectedTempFile $Item.FullName.Substring($ProjectRoot.Length+1))) { [void]$Files.Add($Item.FullName) }
  }
}
# Не удаляем записи PID, пока зарегистрированный инструмент жив.
$ProcessDir=ProjectPath (SessionTempPath 'processes')
if (Test-Path -LiteralPath $ProcessDir) {
  foreach ($File in Get-ChildItem -LiteralPath $ProcessDir -Filter '*.json' -File) {
    if ($null -ne (OwnedProcess ([IO.File]::ReadAllText($File.FullName)|ConvertFrom-Json))) { throw 'Own tool is still running; stop it before cleanup.' }
  }
}
foreach ($File in $Files) { Remove-Item -LiteralPath $File -Force }
foreach ($Directory in @($Directories | Sort-Object Length -Descending)) {
  if ($Directory -ine $TempRoot -and @(Get-ChildItem -LiteralPath $Directory -Force).Count -eq 0) { Remove-Item -LiteralPath $Directory -Force }
}
Write-Output ('TEMP_CLEARED files='+$Files.Count+' service_files_preserved=true')
