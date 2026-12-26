Set-StrictMode -Version 2.0
$ErrorActionPreference='Stop'
# The workflow ID comes from this process; project scripts share the same prefix.
function CurrentChatId {
  $Value=$env:CODEX_WORKFLOW_CHAT_ID
  if (-not $Value) { $Value=$env:CODEX_THREAD_ID }
  if ($Value -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$') { throw 'A valid chat ID is required.' }
  return $Value
}
function ChatTempPath([string]$Suffix) {
  if (-not $Suffix -or $Suffix -match '(^|[\\/])\.\.([\\/]|$)|^[\\/]|[*?\r\n:]') { throw 'An exact session suffix is required.' }
  return 'temp_fldr/'+(CurrentChatId)+'.'+$Suffix
}
# Parallel workers have private logs, process records, scratch and backups.
function SessionTempPath([string]$Suffix) {
  $Flat=ChatTempPath $Suffix
  if ($env:CODEX_WORKFLOW_REQUEST_MODE -cne 'parallel') { return $Flat }
  $Id=$env:CODEX_WORKFLOW_REQUEST_ID
  if ($Id -notmatch '^[a-z0-9][a-z0-9_.-]{0,119}$' -or $Id -match '[.]$') { throw 'Invalid worker context.' }
  if ($Suffix -ceq 'log') { $Suffix='log.txt' }
  return (ChatTempPath ('jobs/'+$Id+'/'+$Suffix))
}
$ProjectRoot=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$Utf8=[Text.UTF8Encoding]::new($false,$true)
[Console]::OutputEncoding=$Utf8
[Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
# Разрешает точный путь внутри проекта без ссылок и Git-метаданных.
function ProjectPath([string]$Relative) {
  if ([string]::IsNullOrWhiteSpace($Relative) -or [IO.Path]::IsPathRooted($Relative) -or $Relative -match '(^|[\\/])(\.\.|\.git)([\\/]|$)|[*?\r\n]') { throw 'Exact project-relative path required.' }
  if ($Relative -match '[\x00-\x1f:]' -or @($Relative -split '[\\/]' | Where-Object { $_ -and $_ -ne '.' -and $_ -match '[. ]$' }).Count) { throw 'Ambiguous Win32 path is forbidden.' }
  $Full=[IO.Path]::GetFullPath((Join-Path $ProjectRoot $Relative))
  if ($Full -ine $ProjectRoot -and -not $Full.StartsWith($ProjectRoot+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Path escapes project.' }
  for ($Scan=$Full;$Scan.Length -ge $ProjectRoot.Length;$Scan=Split-Path -Parent $Scan) {
    if ((Test-Path -LiteralPath $Scan) -and ((Get-Item -LiteralPath $Scan -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Reparse points are forbidden.' }
    if ($Scan -eq $ProjectRoot) { break }
  }
  $Scoped=[IO.Path]::GetRelativePath($ProjectRoot,$Full).Replace('\','/')
  if ($Scoped -notin @('temp_fldr/codex-command.json','temp_fldr/codex-command.result.json') -and $Scoped -match '^temp_fldr/([A-Za-z0-9_-]+)\.(command\.json|result\.json|runner\.lock|log|jobs(?:/.*)?|control(?:/.*)?|backups(?:/.*)?|logs(?:/.*)?|processes(?:/.*)?|scratch(?:/.*)?|project_check\.json)$' -and $Matches[1] -cne (CurrentChatId)) { throw 'Another chat owns this temporary path.' }
  return $Full
}
# Читает необязательное поле, сохраняя false и ноль.
function Field($Object,[string]$Name,$Default=$null) {
  if ($null -eq $Object) { return $Default }
  $Property=$Object.PSObject.Properties[$Name]
  if ($null -eq $Property) { return $Default }
  return $Property.Value
}
# Выбирает строгую кодировку без потери непредставимых символов.
function TextEncoding([string]$Name) {
  if ($Name -eq 'Utf8') { return $Utf8 }
  if ($Name -eq 'Windows1251') { return [Text.Encoding]::GetEncoding(1251,[Text.EncoderExceptionFallback]::new(),[Text.DecoderExceptionFallback]::new()) }
  throw 'Supported encodings: Utf8, Windows1251.'
}
. (Join-Path $PSScriptRoot 'Workflow-Access.ps1')
# Записывает текст после проверки конечного пути вызывающей функцией.
function WriteTextFile([string]$File,[string]$Text,[string]$Encoding='Utf8',[string]$Eol='CRLF',[string]$RootName='project') {
  $Extension=[IO.Path]::GetExtension($File)
  if ([IO.Path]::GetFileName($File) -eq 'gradlew') { $Extension='.sh' }
  if ($Extension -in @('.markdown','.conf','.psd1','.py','.dof','.html','.htm','.css','.js','.lua','.ts')) { $Extension='.txt' }
  if ($Extension -notin @('.md','.txt','.log','.json','.jsonc','.yaml','.yml','.toml','.ps1','.psm1','.c','.h','.pas','.inc','.dpr','.dproj','.dfm','.cfg','.ini','.xml','.kt','.kts','.java','.gradle','.properties','.csv','.map','.ld','.sct','.in','.gitignore','.gitattributes','.editorconfig','.sh','.bat','.cmd','.gdb','.jlink','.uvprojx','.s','.S')) { throw 'Text extension is not allowed.' }
  $Text=$Text.Replace([string][char]13+[char]10,[string][char]10).Replace([string][char]13,[string][char]10)
  if ($Eol -eq 'CRLF') { $Text=$Text.Replace([string][char]10,[string][char]13+[char]10) } elseif ($Eol -ne 'LF') { throw 'Invalid EOL.' }
  $Bytes=(TextEncoding $Encoding).GetBytes($Text)
  $Base=FileRoot ([pscustomobject]@{root=$RootName}) $true
  $Relative=[IO.Path]::GetRelativePath($Base.path,$File).Replace('\','/')
  $Handle=OpenWorkflowFile $File ([IO.FileMode]::Create) ([IO.FileAccess]::Write) ([IO.FileShare]::Read) $Relative -RootName $RootName
  try {$Handle.Write($Bytes,0,$Bytes.Length)} finally {$Handle.Dispose()}
}
function SaveText([string]$Relative,[string]$Text,[string]$Encoding='Utf8',[string]$Eol='CRLF') {
  WriteTextFile (ProjectPath $Relative) $Text $Encoding $Eol
}
# Именованные внешние корни задаются локальным профилем, а не путями запроса.
function FileRoot($Request,[bool]$Write=$false) {
  $Name=[string](Field $Request 'root' 'project')
  if ($Name -eq 'project') { return [pscustomobject]@{name='project';path=$ProjectRoot;writable=$true} }
  if ($Name -notmatch '^[a-z][a-z0-9_-]{0,39}$') { throw 'A configured file root name is required.' }
  $Tools=LocalTools
  $Profile=Field (Field $Tools 'file_roots') $Name
  if ($null -eq $Profile -or -not (Field $Profile 'ready' $false)) { throw ('File root is not configured: '+$Name) }
  $Writable=[bool](Field $Profile 'writable' $false)
  if ($Write -and -not $Writable) { throw ('File root is read-only: '+$Name) }
  $Base=[string](Field $Profile 'path' '')
  $Key=[string](Field $Profile 'toolchain_key' '')
  if ($Base -and $Key) { throw 'Choose path or toolchain_key for a file root.' }
  if ($Key) { $Base=[string](Field $Tools $Key '') }
  if (-not $Base -or -not [IO.Path]::IsPathRooted($Base)) { throw 'Configure an absolute file root.' }
  $Full=[IO.Path]::GetFullPath($Base).TrimEnd('\','/')
  if ($Full -match '(^|[\\/])\.git([\\/]|$)') { throw 'Git metadata cannot be a configured file root.' }
  if (-not (Test-Path -LiteralPath $Full -PathType Container)) { throw 'Configured file root is missing.' }
  for ($Scan=$Full;$Scan;$Scan=Split-Path -Parent $Scan) {
    if ((Get-Item -LiteralPath $Scan -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse points are forbidden in file roots.' }
  }
  return [pscustomobject]@{name=$Name;path=$Full;writable=$Writable}
}
function ActionFilePath($Request,[string]$Relative,[bool]$Write=$false) {
  $Root=FileRoot $Request $Write
  if ($Root.name -eq 'project') {
    $File=ProjectPath $Relative
    if ($Write -and (WorkflowJournalFile $File)) {throw 'Request journal entries are immutable service data; stage a new unique request ID.'}
    if ($Write -and $File -match '(^|[\\/])(\.codex|\.agents|\.aws)([\\/]|$)') { throw 'Protected context directories are read-only.' }
    return $File
  }
  if ([string]::IsNullOrWhiteSpace($Relative) -or [IO.Path]::IsPathRooted($Relative) -or $Relative -match '(^|[\\/])(\.\.|\.git)([\\/]|$)|[*?\r\n:]') { throw 'Exact root-relative path required.' }
  if ($Relative -match '[\x00-\x1f:]' -or @($Relative -split '[\\/]' | Where-Object { $_ -and $_ -ne '.' -and $_ -match '[. ]$' }).Count) { throw 'Ambiguous Win32 path is forbidden.' }
  $Full=[IO.Path]::GetFullPath((Join-Path $Root.path $Relative))
  if ($Full -ine $Root.path -and -not $Full.StartsWith($Root.path+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Path escapes configured file root.' }
  if ($Write -and $Full -match '(^|[\\/])(\.codex|\.agents|\.aws)([\\/]|$)') { throw 'Protected context directories are read-only.' }
  $Scoped='/'+[IO.Path]::GetRelativePath($Root.path,$Full).Replace('\','/')
  if ($Scoped -match '/temp_fldr/([A-Za-z0-9_-]+)\.(command\.json|result\.json|runner\.lock|log|jobs(?:/.*)?|control(?:/.*)?|backups(?:/.*)?|logs(?:/.*)?|processes(?:/.*)?|scratch(?:/.*)?|project_check\.json)$' -and $Matches[1] -cne (CurrentChatId)) { throw 'Another chat owns this temporary path.' }
  for ($Scan=$Full;$Scan.Length -ge $Root.path.Length;$Scan=Split-Path -Parent $Scan) {
    if ((Test-Path -LiteralPath $Scan) -and ((Get-Item -LiteralPath $Scan -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Reparse points are forbidden.' }
    if ($Scan -ieq $Root.path) { break }
  }
  return $Full
}
function SaveActionText($Request,[string]$Relative,[string]$Text,[string]$Encoding='Utf8',[string]$Eol='CRLF') {
  WriteTextFile (ActionFilePath $Request $Relative $true) $Text $Encoding $Eol -RootName ([string](Field $Request 'root' 'project'))
}
function BackupActionText($Request,[string]$Relative) {
  $Root=FileRoot $Request $true
  if ($Root.name -eq 'project') { BackupText $Relative;return }
  $Source=ActionFilePath $Request $Relative $true
  $Target=ProjectPath (SessionTempPath ('backups/roots/'+$Root.name+'/'+[Guid]::NewGuid().ToString('N')+'/'+$Relative))
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Target))
  [IO.File]::Copy($Source,$Target,$false)
}
function ListFileRoots {
  FileRoot $null | ConvertTo-Json -Compress
  $Roots=Field (LocalTools) 'file_roots'
  if ($null -ne $Roots) {
    foreach ($Property in $Roots.PSObject.Properties) {
      if (Field $Property.Value 'ready' $false) { FileRoot ([pscustomobject]@{root=$Property.Name}) | ConvertTo-Json -Compress }
    }
  }
}
# Читает пути данных; значения по умолчанию нужны локальным тестовым fixtures.
function DataPaths {
  $LayoutFile=ProjectPath 'project-layout.json'
  if (Test-Path -LiteralPath $LayoutFile -PathType Leaf) { return (Field ([IO.File]::ReadAllText($LayoutFile)|ConvertFrom-Json) 'paths') }
  return $null
}
# Возвращает относительный путь постоянного состояния скриптов.
function WorkflowPath([string]$Suffix) {
  $Base=[string](Field (DataPaths) 'workflow_state' 'working_data/workflow_state')
  $Relative=$Base.TrimEnd('/','\')+'/'+$Suffix
  [void](ProjectPath $Relative)
  return $Relative
}
# Локальный working_data целиком исключается из Git и поставки.
function LocalDataPath([string]$Relative) {
  $Name=($Relative.Replace('\','/') -replace '^(?:\./)+','').TrimEnd('/')
  $Paths=DataPaths
  $Working=[string](Field $Paths 'working_data' 'working_data')
  foreach ($Base in @('working_data',$Working)) {
    $Prefix=$Base.Replace('\','/').TrimEnd('/')
    if ($Prefix -and ($Name -ieq $Prefix -or $Name.StartsWith($Prefix+'/',[StringComparison]::OrdinalIgnoreCase))) { return $true }
  }
  $Bases=@([string](Field $Paths 'books' 'working_data/books'),[string](Field $Paths 'workflow_state' 'working_data/workflow_state'),[string](Field $Paths 'migrations' 'working_data/migrations'))
  foreach ($Base in $Bases) {
    $Prefix=$Base.Replace('\','/').TrimEnd('/')+'/'
    if ($Name.StartsWith($Prefix,[StringComparison]::OrdinalIgnoreCase)) { return ($Name.Substring($Prefix.Length) -ine 'README.md') }
  }
  return $false
}
# Поставляемые шаблоны temp_fldr внутри assets не являются рабочими данными.
function TemplateTempAssetPath([string]$Relative) {
  $Name=($Relative.Replace('\','/') -replace '^(?:\./)+','')
  if ($Name -match '^(temp_fldr|template_out)(/|$)') { return $false }
  return ($Name -match '(^|/)assets/(base|template-library)/temp_fldr(/|$)')
}
# Единая политика исключения локальных данных, секретов и формируемых файлов.
function ExcludedProjectFile([string]$Relative) {
  $Name=$Relative.Replace('\','/')
  if (LocalDataPath $Name) { return $true }
  if ($Name -match '^books/' -or ($Name -match '(^|/)(temp_fldr|template_out)(/|$)' -and -not (TemplateTempAssetPath $Name))) { return $true }
  if ($Name -match '(^|/)(build|\.gradle|\.kotlin|node_modules|objects|listings|dcus|bin|\.idea|\.git)(/|$)|(^|/)signing/local/|(^|/)(toolchains\.local\.json|local\.properties)$|\.(jks|keystore|pfx|p12)$|(^|/)route/[^/]+\.did$') { return $true }
  $Leaf=[IO.Path]::GetFileName($Name)
  foreach ($Mask in @('*.BAK','*.dcu','*.~pas','*.~dfm','*.~dsk','*.c~','*.h~','*.~d*','*.tmp','*.o','*.obj','*.ppu','*.crf','*.d','*__i','*.axf','*.lst','*.map','*.cdb','*.hdb','*.sdo','*.hsd','*.tdf','*.vo','*.tdb','*.ddb','*.dep','*.~*~','JLinkLog.txt','JLinkLogOverride.log','OnlineDRC.ERR.txt','*.err','*.~(*.zip','*.exe','*.elf','*.identcache','*.dsk','*.bin','*.zip','*.7z','*.rar','*.tar','*.tgz','*.gz','*.bz2','*.xz','*.zst','*.tbz2','*.txz','*.drc','*.local','*.hex','*.uvguix.*','*.log','*.log.txt','*build_log.htm','*.apk','*.aab')) { if ($Leaf -like $Mask) { return $true } }
  return $false
}
# Durable identities survive temp cleanup and cannot be edited as ordinary project text.
function WorkflowJournalFile([string]$Path) {
  $Full=if ([IO.Path]::IsPathRooted($Path)) {[IO.Path]::GetFullPath($Path)} else {ProjectPath $Path}
  $Base=ProjectPath (WorkflowPath 'requests')
  return ($Full -ieq $Base -or $Full.StartsWith($Base+'\',[StringComparison]::OrdinalIgnoreCase))
}
# All workflow locks are service files; shared names include their resource.
function WorkflowLockFile([string]$Relative) {
  return ($Relative.Replace('\','/') -match '(^|/)temp_fldr/(project\.runner\.lock|project\.[A-Za-z0-9_-]+\.runner\.lock|[A-Za-z0-9_-]+\.runner\.lock|[A-Za-z0-9_-]+\.control/maintenance\.runner\.lock)$')
}
# Защищает служебные файлы непосредственно в любой temp_fldr.
function ProtectedTempFile([string]$Relative) {
  return ((WorkflowLockFile $Relative) -or $Relative.Replace('\','/') -match '(^|/)temp_fldr/(codex-command(\.result)?\.json|README\.md|project\.runner\.lock|[A-Za-z0-9_-]+\.(command\.json|result\.json|log))$')
}
# Возвращает файлы, исключая служебные данные и артефакты.
function ProjectFiles([string]$Relative,$Diagnostics=$null) {
  $Directory=ProjectPath $Relative
  if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return @(Get-Item -LiteralPath $Directory) }
  $Pending=[Collections.Generic.Stack[string]]::new();$Pending.Push($Directory)
  while ($Pending.Count) {
    foreach ($Item in Get-ChildItem -LiteralPath $Pending.Pop() -Force) {
      $RelativeName=$Item.FullName.Substring($ProjectRoot.Length+1)
      if ($Item.Name -eq '.git' -or ($Item.PSIsContainer -and $Item.Name -match '^(temp(_.*)?|tmp(_.*)?|.*_tmp(_.*)?|template_out|build|\.gradle|\.kotlin|node_modules|local|objects|listings|dcus|bin)$' -and -not (TemplateTempAssetPath $RelativeName))) {
        if ($null -ne $Diagnostics) {
          if ($Item.PSIsContainer) { $Diagnostics.excluded_directories.Add([pscustomobject]@{path=$RelativeName.Replace('\','/');reason='project_policy'}) }
          else { $Diagnostics.excluded_files++ }
        }
        continue
      }
      if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in tree.' }
      $PolicyName=$RelativeName
      if ($Directory.StartsWith((ProjectPath 'temp_fldr')+'\',[StringComparison]::OrdinalIgnoreCase)) { $PolicyName=$Item.Name }
      if ($Item.PSIsContainer) {
        if (-not (LocalDataPath ($RelativeName+'/README.md'))) { $Pending.Push($Item.FullName) }
        elseif ($null -ne $Diagnostics) { $Diagnostics.excluded_directories.Add([pscustomobject]@{path=$RelativeName.Replace('\','/');reason='local_data'}) }
      } elseif (-not (ExcludedProjectFile $PolicyName)) { $Item }
      elseif ($null -ne $Diagnostics) { $Diagnostics.excluded_files++ }
    }
  }
}
# Читает выбранный профиль и блокирует ненастроенные внешние действия.
function ToolkitProfile([string]$Name) {
  $Profiles=[IO.File]::ReadAllText((ProjectPath 'toolkit-profiles.json'))|ConvertFrom-Json
  $Profile=Field $Profiles $Name
  if ($null -eq $Profile -or -not (Field $Profile 'ready' $false)) { throw ($Name+' profile is not configured (ready=false).') }
  return $Profile
}
# Читает локальные пути инструментов только после проверки профиля.
function LocalTools { return ([IO.File]::ReadAllText((ProjectPath 'toolchains.local.json'))|ConvertFrom-Json) }
# Запрещает пустое имя, подстановки shell и аргументы вместо пути к инструменту.
function ToolPath($Tools,[string]$Name) {
  $Path=[string](Field $Tools $Name '')
  if (-not $Path -or -not [IO.Path]::IsPathRooted($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ('Configure exact tool path: '+$Name) }
  return $Path
}
# Сохраняет только собственный PID вместе с временем старта и путём EXE.
function RegisterTool($Process,[string]$Label) {
  $Record=[ordered]@{pid=$Process.Id;started=$Process.StartTime.ToUniversalTime().ToString('o');exe=$Process.Path;root=$ProjectRoot;label=$Label;chat_id=CurrentChatId}
  SaveText (SessionTempPath ('processes/'+$Process.Id+'.json')) ($Record|ConvertTo-Json)
}
# Проверяет запись процесса повторно, чтобы не завершить повторно использованный PID.
function ProcessUtcTicks($Value) {
  if ($Value -is [DateTimeOffset]) { return $Value.UtcTicks }
  if ($Value -is [DateTime]) {
    if ($Value.Kind -eq [DateTimeKind]::Unspecified) { return [DateTime]::SpecifyKind($Value,[DateTimeKind]::Utc).Ticks }
    return $Value.ToUniversalTime().Ticks
  }
  if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value)) { return $null }
  $Parsed=[DateTimeOffset]::MinValue
  $Style=[Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
  if (-not [DateTimeOffset]::TryParse($Value,[Globalization.CultureInfo]::InvariantCulture,$Style,[ref]$Parsed)) { return $null }
  return $Parsed.UtcTicks
}
function OwnedProcess($Record) {
  try {
    if ([string](Field $Record 'chat_id' '') -cne (CurrentChatId) -or [string](Field $Record 'root' '') -ine $ProjectRoot) { return $null }
    $ProcessId=0
    if (-not [int]::TryParse([string](Field $Record 'pid' ''),[ref]$ProcessId) -or $ProcessId -lt 1) { return $null }
    $Started=ProcessUtcTicks (Field $Record 'started')
    if ($null -eq $Started) { return $null }
    $Process=Get-Process -Id $ProcessId -ErrorAction Stop
    if ($Process.Path -ine [string](Field $Record 'exe' '') -or $Process.StartTime.ToUniversalTime().Ticks -ne $Started) { return $null }
    return $Process
  } catch { return $null }
}
# Запускает фиксированный инструмент action с timeout, журналом и точным exit code.

# Conservative upper bound for the encoded Windows command line, including quotes.
function NativeArgumentCost([string[]]$Arguments) {
  $Length=0
  foreach ($Argument in $Arguments) { $Length+=2*([string]$Argument).Length+3 }
  return $Length
}

# Builds only a single validated BAT/CMD invocation; raw shell text is never accepted.
function BatchCommandLine([string]$File,[string[]]$Arguments,[ValidateSet('NativeForward','BatchLiteral')][string]$BatchArgumentMode='NativeForward') {
  if (-not [IO.Path]::IsPathRooted($File) -or -not [IO.File]::Exists($File) -or [IO.Path]::GetExtension($File) -notin @('.bat','.cmd') -or $File -match '[\x00-\x1f"&|<>^%!]') {throw 'A safe absolute BAT/CMD file is required.'}
  $Words=@('"'+$File+'"')
  foreach ($Argument in $Arguments) {
    if ($null -eq $Argument -or $Argument -match '[\x00-\x1f"&|<>^%!]') {throw 'Unsupported BAT/CMD argument.'}
    # Native wrappers forward %* to an EXE; double trailing slashes before its closing quote.
    $Tail=if ($BatchArgumentMode -eq 'NativeForward') {[regex]::Match($Argument,'\\+$').Value} else {''}
    $Words+=('"'+$Argument+$Tail+'"')
  }
  $Line='/d /s /v:off /c "'+($Words -join ' ')+'"'
  if ($Line.Length -gt 8000) {throw 'BAT/CMD command line exceeds its bounded budget.'}
  return $Line
}
# On decoding failure the preview is byte-escaped; full bytes are retained by CaptureTool.
function ReadToolOutput([byte[]]$Bytes,[Text.Encoding]$Encoding,[string]$EncodingName,[string]$StreamName) {
  $Memory=[IO.MemoryStream]::new($Bytes,$false);$Reader=$null
  try {
    $Reader=[IO.StreamReader]::new($Memory,$Encoding,$true,1024,$true)
    try {return [pscustomobject]@{text=$Reader.ReadToEnd();error=''}}
    catch {
      $Cause=$_.Exception
      while ($null -ne $Cause.InnerException) {$Cause=$Cause.InnerException}
      if ($Cause -isnot [Text.DecoderFallbackException]) {throw}
      $Preview=[Text.StringBuilder]::new()
      [void]$Preview.Append('['+$StreamName+' byte-escaped; '+$EncodingName+' decode failed] ')
      for ($Index=0;$Index -lt [Math]::Min($Bytes.Length,4096);$Index++) {
        $Byte=$Bytes[$Index]
        if (($Byte -ge 32 -and $Byte -le 126 -and $Byte -ne 92) -or $Byte -in @(9,10,13)) {[void]$Preview.Append([char]$Byte)}
        else {[void]$Preview.Append(('\x{0:X2}' -f $Byte))}
      }
      if ($Bytes.Length -gt 4096) {[void]$Preview.Append(' [preview truncated; see raw bytes]')}
      return [pscustomobject]@{text=$Preview.ToString();error=$Cause.Message}
    }
  } finally {if ($null -ne $Reader) {$Reader.Dispose()};$Memory.Dispose()}
}
function Wait-CapturedToolExit($Process,[int]$TimeoutMilliseconds,[scriptblock]$ProgressPoll=$null) {
  # Existing callers keep the original Process.WaitForExit behavior.
  if ($null -eq $ProgressPoll) { return $Process.WaitForExit($TimeoutMilliseconds) }
  if ($TimeoutMilliseconds -lt -1) { throw 'Invalid process timeout.' }
  $Timer=[Diagnostics.Stopwatch]::StartNew()
  $NextPoll=0L;$ProgressFailed=$false
  while ($true) {
    if (-not $ProgressFailed -and $Timer.ElapsedMilliseconds -ge $NextPoll) {
      try { [void](& $ProgressPoll $Process) }
      catch { Write-Warning ('Progress display unavailable: '+$_.Exception.Message);$ProgressFailed=$true }
      $NextPoll=$Timer.ElapsedMilliseconds+1000
    }
    if ($TimeoutMilliseconds -ge 0 -and $Timer.ElapsedMilliseconds -ge $TimeoutMilliseconds) {
      return $Process.HasExited
    }
    $Slice=if ($TimeoutMilliseconds -lt 0) {250} else {[Math]::Max(1,[Math]::Min(250,$TimeoutMilliseconds-$Timer.ElapsedMilliseconds))}
    if ($Process.WaitForExit([int]$Slice)) {
      if (-not $ProgressFailed) {
        try { [void](& $ProgressPoll $Process) } catch { Write-Warning ('Final progress display unavailable: '+$_.Exception.Message) }
      }
      return $true
    }
  }
}

function CaptureTool([string]$Exe,[string[]]$Arguments,[string]$WorkingDirectory,[string]$Label,[hashtable]$Environment=@{},[int[]]$Allowed=@(0),[int]$Timeout=900,[string]$StdoutEncoding='Utf8',[string]$InputFile='',[switch]$RawStdout,[string]$CmdFile='',[string]$StderrEncoding='',[ValidateSet('NativeForward','BatchLiteral')][string]$BatchArgumentMode='NativeForward',[scriptblock]$ProgressPoll=$null) {
  if ($Label -notmatch '^[A-Za-z0-9_-]+$' -or $Timeout -lt 1 -or $Timeout -gt 3600) { throw 'Invalid process settings.' }
  if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) { throw ('Tool missing: '+$Exe) }
  if ((NativeArgumentCost (@($Exe)+$Arguments)) -gt 24000) { throw 'Command line exceeds the conservative budget; use an input/response file, stdin or semantic batches in this action.' }
  $Codec=TextEncoding $StdoutEncoding
  if (-not $StderrEncoding) {$StderrEncoding=$StdoutEncoding}
  $ErrorCodec=TextEncoding $StderrEncoding
  $InputPath=''
  if ($InputFile) { $InputPath=ProjectPath $InputFile;if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) { throw 'Missing project input file.' } }
  $Start=[Diagnostics.ProcessStartInfo]::new();$Start.FileName=$Exe;$Start.WorkingDirectory=$WorkingDirectory
  $Start.UseShellExecute=$false;$Start.CreateNoWindow=$true
  $Start.RedirectStandardOutput=$true;$Start.RedirectStandardError=$true
  $Start.RedirectStandardInput=[bool]$InputPath
  if ($CmdFile) {
    if ($Exe -ine (Join-Path $env:SystemRoot 'System32/cmd.exe')) {throw 'CmdFile is restricted to the system cmd.exe.'}
    $Start.Arguments=BatchCommandLine $CmdFile $Arguments $BatchArgumentMode
  } else {
    foreach ($Argument in $Arguments) {$Start.ArgumentList.Add($Argument)}
  }
  foreach ($Name in @('GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE','GIT_OBJECT_DIRECTORY','GIT_ALTERNATE_OBJECT_DIRECTORIES')) { [void]$Start.Environment.Remove($Name) }
  foreach ($Key in $Environment.Keys) { $Start.Environment[$Key]=[string]$Environment[$Key] }
  $Process=[Diagnostics.Process]::new();$Process.StartInfo=$Start
  $StartedProcess=$false;$InputStream=$null;$Elapsed=[Diagnostics.Stopwatch]::StartNew()
  $OutBuffer=[IO.MemoryStream]::new();$ErrBuffer=[IO.MemoryStream]::new()
  $Cancellation=[Threading.CancellationTokenSource]::new($Timeout*1000)
  try {
    [void]$Process.Start();$StartedProcess=$true
    RegisterTool $Process $Label
    # Drain bytes before decoding: a decoder exception must never leave a child pipe full.
    $Out=$Process.StandardOutput.BaseStream.CopyToAsync($OutBuffer,81920,$Cancellation.Token)
    $Err=$Process.StandardError.BaseStream.CopyToAsync($ErrBuffer,81920,$Cancellation.Token)
    if ($InputPath) {
      $InputStream=[IO.File]::OpenRead($InputPath)
      $InputTask=$InputStream.CopyToAsync($Process.StandardInput.BaseStream,81920,$Cancellation.Token)
      $Remaining=[Math]::Max(1,[int]($Timeout*1000-$Elapsed.ElapsedMilliseconds))
      if (-not $InputTask.Wait($Remaining)) { throw ($Label+' stdin timed out.') }
      [void]$InputTask.GetAwaiter().GetResult();$Process.StandardInput.Close()
    }
    $Remaining=[Math]::Max(1,[int]($Timeout*1000-$Elapsed.ElapsedMilliseconds))
    if (-not (Wait-CapturedToolExit $Process $Remaining $ProgressPoll)) { throw ($Label+' timed out; own process tree stopped.') }
    $Drain=[Threading.Tasks.Task]::WhenAll([Threading.Tasks.Task[]]@($Out,$Err))
    $Remaining=[Math]::Max(1,[int]($Timeout*1000-$Elapsed.ElapsedMilliseconds))
    if (-not $Drain.Wait($Remaining)) { throw ($Label+' output timed out.') }
    [void]$Drain.GetAwaiter().GetResult()
    $Bytes=$OutBuffer.ToArray();$ErrorBytes=$ErrBuffer.ToArray();$NativeExit=$Process.ExitCode
    $Output=if ($RawStdout) {[pscustomobject]@{text='';error=''}} else {ReadToolOutput $Bytes $Codec $StdoutEncoding 'stdout'}
    $ErrorOutput=ReadToolOutput $ErrorBytes $ErrorCodec $StderrEncoding 'stderr'
    $DecodeErrors=@(
      if ($Output.error) {[pscustomobject]@{stream='stdout';encoding=$StdoutEncoding;message=$Output.error}}
      if ($ErrorOutput.error) {[pscustomobject]@{stream='stderr';encoding=$StderrEncoding;message=$ErrorOutput.error}}
    )
    $RawOutput='';$RawError=''
    if ($DecodeErrors.Count) {
      $Stem=$Label+'-'+$Process.Id+'-'+[Guid]::NewGuid().ToString('N')
      $RawOutput=SessionTempPath ('logs/'+$Stem+'.stdout.bin')
      $RawError=SessionTempPath ('logs/'+$Stem+'.stderr.bin')
      [void][IO.Directory]::CreateDirectory((Split-Path -Parent (ProjectPath $RawOutput)))
      [IO.File]::WriteAllBytes((ProjectPath $RawOutput),$Bytes)
      [IO.File]::WriteAllBytes((ProjectPath $RawError),$ErrorBytes)
    }
    $Diagnostic=SessionTempPath ('logs/'+$Label+'.native.json')
    $Native=[ordered]@{exe=$Exe;command_file=$CmdFile;batch_argument_mode=$(if ($CmdFile) {$BatchArgumentMode} else {''});working_directory=$WorkingDirectory;exit_code=$NativeExit;stdout_encoding=$StdoutEncoding;stderr_encoding=$StderrEncoding;stdout_bytes=$Bytes.Length;stderr_bytes=$ErrorBytes.Length;decode_errors=$DecodeErrors;raw_stdout=$RawOutput;raw_stderr=$RawError}
    SaveText $Diagnostic ($Native|ConvertTo-Json -Depth 8)
    $Stdout=$Output.text;$Stderr=$ErrorOutput.text
    $Log=if ($RawStdout) {'RAW_STDOUT_BYTES='+$Bytes.Length+[Environment]::NewLine} else {$Stdout}
    if ($DecodeErrors.Count) {$Log+=[Environment]::NewLine+'DECODE_ERROR; diagnostics='+$Diagnostic+[Environment]::NewLine}
    SaveText (SessionTempPath ('logs/'+$Label+'.log')) ($Log+$Stderr)
    $Detail=$Stderr.Trim()
    if ($DecodeErrors.Count) {$Detail+='; output decoding failed; raw bytes and native exit code: '+$Diagnostic}
    if ($NativeExit -notin $Allowed -or $DecodeErrors.Count) {
      $Failure=[InvalidOperationException]::new($Label+' failed, exit='+$NativeExit+': '+$Detail)
      $Failure.Data['NativeExitCode']=$NativeExit;$Failure.Data['DiagnosticsPath']=$Diagnostic
      throw $Failure
    }
    $Result=[pscustomobject]@{stdout=$Stdout;stderr=$Stderr;code=$NativeExit;diagnostics=$Diagnostic}
    if ($RawStdout) {$Result|Add-Member -NotePropertyName stdout_bytes -NotePropertyValue $Bytes}
    return $Result
  } catch {
    if ($StartedProcess -and -not $Process.HasExited) { $Process.Kill($true);[void]$Process.WaitForExit(5000) }
    if ($Cancellation.IsCancellationRequested) { throw ($Label+' timed out; own process tree stopped.') }
    throw
  } finally {
    $Cancellation.Cancel()
    if ($null -ne $InputStream) { $InputStream.Dispose() }
    $Process.Dispose();$OutBuffer.Dispose();$ErrBuffer.Dispose();$Cancellation.Dispose()
  }
}
# Печатает результат инструмента, не теряя его ошибку.
function RunTool([string]$Exe,[string[]]$Arguments,[string]$WorkingDirectory,[string]$Label,[hashtable]$Environment=@{},[int[]]$Allowed=@(0),[int]$Timeout=900) {
  $Result=CaptureTool $Exe $Arguments $WorkingDirectory $Label $Environment $Allowed $Timeout
  Write-Output ($Result.stdout+$Result.stderr)
  if ($Result.code) { Write-Warning ($Label+' exit='+$Result.code) }
}
# Native EXE retains ArgumentList; only BAT/CMD uses cmd.exe's own quoting contract.
function CaptureWindowsCommand([string]$File,[string[]]$Arguments,[string]$WorkingDirectory,[string]$Label,[hashtable]$Environment=@{},[int[]]$Allowed=@(0),[int]$Timeout=900,[string]$StdoutEncoding='Utf8',[string]$StderrEncoding='',[ValidateSet('NativeForward','BatchLiteral')][string]$BatchArgumentMode='NativeForward') {
  $Extension=[IO.Path]::GetExtension($File).ToLowerInvariant()
  if ($Extension -in @('.bat','.cmd')) {
    return CaptureTool (Join-Path $env:SystemRoot 'System32/cmd.exe') $Arguments $WorkingDirectory $Label $Environment $Allowed $Timeout $StdoutEncoding -CmdFile $File -StderrEncoding $StderrEncoding -BatchArgumentMode $BatchArgumentMode
  }
  if ($Extension -ne '.exe') {throw 'Configured Windows command must be EXE, BAT or CMD.'}
  return CaptureTool $File $Arguments $WorkingDirectory $Label $Environment $Allowed $Timeout $StdoutEncoding -StderrEncoding $StderrEncoding
}
function RunWindowsCommand([string]$File,[string[]]$Arguments,[string]$WorkingDirectory,[string]$Label,[hashtable]$Environment=@{},[int[]]$Allowed=@(0),[int]$Timeout=900,[ValidateSet('NativeForward','BatchLiteral')][string]$BatchArgumentMode='NativeForward') {
  $Result=CaptureWindowsCommand $File $Arguments $WorkingDirectory $Label $Environment $Allowed $Timeout -BatchArgumentMode $BatchArgumentMode
  Write-Output ($Result.stdout+$Result.stderr)
  if ($Result.code) {Write-Warning ($Label+' exit='+$Result.code)}
}
# Вычисляет отпечаток исходных файлов выбранного компонента.
function SourceFingerprint([string]$Relative) {
  $Lines=@(ProjectFiles $Relative | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($ProjectRoot.Length+1)+' '+(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash })
  $Hash=[Security.Cryptography.SHA256]::Create()
  try { return [Convert]::ToHexString($Hash.ComputeHash($Utf8.GetBytes(($Lines -join [char]10)))) } finally { $Hash.Dispose() }
}
# Проверяет результат последней сборки и хеши файлов перед аппаратным действием.
function VerifiedBuild([string]$Component) {
  $Result=[IO.File]::ReadAllText((ProjectPath (WorkflowPath ('builds/'+$Component+'.json'))))|ConvertFrom-Json
  $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
  if (-not $Result.success -or $Result.fingerprint -ne (BuildFingerprint $Component)) { throw 'Build is missing, failed or stale.' }
  foreach ($Entry in $Result.artifacts) {
    if ((Get-FileHash -LiteralPath (ProjectPath $Entry.path) -Algorithm SHA256).Hash -ne $Entry.sha256) { throw 'Build artifact changed.' }
  }
  return $Result
}
# Создаёт резервную копию перед изменением текстового файла.
function BackupText([string]$Relative) {
  $Source=ProjectPath $Relative
  $Target=ProjectPath (SessionTempPath ('backups/'+[Guid]::NewGuid().ToString('N')+'/'+$Relative))
  [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Target))
  [IO.File]::Copy($Source,$Target,$false)
}
# Учитывает внешние для компонента локальные исходники, в частности модифицированную VCL.
function BuildFingerprint([string]$Component) {
  $Layout=[IO.File]::ReadAllText((ProjectPath 'project-layout.json'))|ConvertFrom-Json
  $Paths=@([string]$Layout.paths.$Component)+@(Field $Layout.profiles.$Component 'fingerprint_paths' @())
  $Values=@($Paths|ForEach-Object { SourceFingerprint $_ })
  $Hash=[Security.Cryptography.SHA256]::Create()
  try { return [Convert]::ToHexString($Hash.ComputeHash($Utf8.GetBytes(($Values -join [char]10)))) } finally { $Hash.Dispose() }
}

# Create both service JSON files for this chat before its first action.
function InitializeChatFiles {
  $Chat=CurrentChatId
  $CommandRelative=ChatTempPath 'command.json'
  $ResultRelative=ChatTempPath 'result.json'
  $CommandFile=ProjectPath $CommandRelative
  $ResultFile=ProjectPath $ResultRelative
  $Created=[Collections.Generic.List[string]]::new()
  foreach ($Relative in @($CommandRelative,$ResultRelative)) {
    $Snapshot=WorkflowServiceJsonState $Relative
    if ($Snapshot.state -eq 'corrupt') { throw ('Damaged service JSON: '+$Relative+'. No action was started. Run the same runner with -RepairChatJson to back up and repair this chat state; do not edit service JSON directly. '+$Snapshot.reason) }
    if ($Snapshot.state -eq 'valid' -and [string](Field $Snapshot.data 'chat_id' '') -cne $Chat) { throw 'Existing service JSON has a different or missing chat_id.' }
  }
  if (-not (Test-Path -LiteralPath $CommandFile)) {
    $Initial=[ordered]@{schema_version=2;chat_id=$Chat;id='init-'+[Guid]::NewGuid().ToString('N');action='ChatReady'}
    SaveText $CommandRelative ($Initial|ConvertTo-Json -Compress)
    $Created.Add($CommandRelative)
  }
  if (-not (Test-Path -LiteralPath $ResultFile)) {
    $Initial=[ordered]@{schema_version=2;chat_id=$Chat;id='init-'+[Guid]::NewGuid().ToString('N');action='InitializeChat';status='initialized';message='No project action has run.'}
    SaveText $ResultRelative ($Initial|ConvertTo-Json -Compress)
    $Created.Add($ResultRelative)
  }
  return [pscustomobject]@{chat_id=$Chat;command=$CommandRelative;result=$ResultRelative;created=@($Created.ToArray())}
}

# Read only this chat's service files; I/O denial is not JSON corruption.
function WorkflowServiceJsonState([string]$Relative) {
  if ($Relative -cnotin @((ChatTempPath 'command.json'),(ChatTempPath 'result.json'))) { throw 'Exact own service JSON path required.' }
  $File=ProjectPath $Relative
  try {
    $Info=[IO.FileInfo]::new($File)
    if ($Info.Length -gt 64MB) { throw ('Service JSON exceeds the 64 MiB recovery limit: '+$Relative) }
    $Bytes=[IO.File]::ReadAllBytes($File)
  } catch {
    $Cause=$_.Exception
    while ($null -ne $Cause.InnerException) { $Cause=$Cause.InnerException }
    if ($Cause -is [IO.FileNotFoundException] -or $Cause -is [IO.DirectoryNotFoundException]) { return [pscustomobject]@{relative=$Relative;state='missing';bytes=$null;sha256='';data=$null;reason='File is absent.'} }
    throw
  }
  $Digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
  $Data=$null;$State='valid';$Reason=''
  try {
    $Text=$Utf8.GetString($Bytes).TrimStart([char]0xFEFF)
    if (-not $Text.Trim() -or $Text.IndexOf([char]0) -ge 0) { throw 'Empty or NUL-containing service JSON.' }
    $Data=ConvertFrom-Json -InputObject $Text -Depth 100 -NoEnumerate
  } catch { $State='corrupt';$Reason=$_.Exception.Message }
  return [pscustomobject]@{relative=$Relative;state=$State;bytes=$Bytes;sha256=$Digest;data=$Data;reason=$Reason}
}
# Explicit maintenance only, before InitializeChatFiles and while own/resource locks are held.
function RepairWorkflowChatJson {
  $Chat=CurrentChatId
  if ($Chat -cne $env:CODEX_THREAD_ID) { throw 'Service JSON repair is restricted to CODEX_THREAD_ID.' }
  $States=@((WorkflowServiceJsonState (ChatTempPath 'command.json')),(WorkflowServiceJsonState (ChatTempPath 'result.json')))
  foreach ($State in $States) {
    if ($State.state -eq 'valid' -and [string](Field $State.data 'chat_id' '') -cne $Chat) {
      throw ('Refusing valid service JSON with a different or missing chat_id: '+$State.relative)
    }
  }
  if (@($States|Where-Object state -eq 'valid').Count -eq 2) {
    return [pscustomobject]@{chat_id=$Chat;status='unchanged';action_started=$false;repaired=@();backup_manifest=$null}
  }
  if (@($States|Where-Object state -eq 'missing').Count -eq 2) {
    return [pscustomobject]@{chat_id=$Chat;status='missing';action_started=$false;repaired=@();backup_manifest=$null;next_step='Run -InitializeChat.'}
  }
  $RecoveryId='recovery-'+[Guid]::NewGuid().ToString('N')
  $Directory=ChatTempPath ('scratch/service-json-recovery-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff')+'-'+[Guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory((ProjectPath $Directory))
  function RecoveryBytes([string]$Relative,[byte[]]$Bytes) {
    $Handle=[IO.File]::Open((ProjectPath $Relative),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try { $Handle.Write($Bytes,0,$Bytes.Length);$Handle.Flush($true) } finally { $Handle.Dispose() }
  }
  $BackupRecords=[Collections.Generic.List[object]]::new()
  foreach ($State in $States) {
    $Backup=$null
    if ($State.state -ne 'missing') {
      $Backup=$Directory+'/'+[IO.Path]::GetFileName($State.relative)+'.bin'
      RecoveryBytes $Backup $State.bytes
      if ((Get-FileHash -LiteralPath (ProjectPath $Backup) -Algorithm SHA256).Hash -cne $State.sha256) { throw ('Recovery backup mismatch: '+$Backup) }
    }
    $BackupRecords.Add([ordered]@{source=$State.relative;state=$State.state;sha256=$State.sha256;bytes=$(if ($null -eq $State.bytes) {0} else {$State.bytes.Length});backup=$Backup;reason=$State.reason})
  }
  # A missing/corrupt result cannot establish whether the old request already ran.
  $ResultUnknown=$States[1].state -ne 'valid'
  $Rewrite=@(0)
  if ($States[0].state -eq 'valid' -and -not $ResultUnknown) { $Rewrite=@() }
  if ($ResultUnknown) { $Rewrite=@(0,1) }
  $ManifestRelative=$Directory+'/manifest.json'
  $Manifest=[ordered]@{schema_version=1;chat_id=$Chat;recovery_id=$RecoveryId;utc=[DateTime]::UtcNow.ToString('o');action_started=$false;previous_request_quarantined=($ResultUnknown -and $States[0].state -eq 'valid');files=@($BackupRecords.ToArray());planned_rewrites=@($Rewrite|ForEach-Object {$States[$_].relative})}
  SaveText $ManifestRelative ($Manifest|ConvertTo-Json -Depth 10)
  $Neutral=[ordered]@{schema_version=2;chat_id=$Chat;id=$RecoveryId;action='ChatReady'}
  $Receipt=[ordered]@{schema_version=2;chat_id=$Chat;id=$RecoveryId;action='RepairChatJson';status='recovery_required';message='Previous action outcome is unknown. Review saved artifacts before staging a new request; no action was repeated.';action_started=$false;backup_manifest=$ManifestRelative}
  $Payloads=@(($Neutral|ConvertTo-Json -Compress),($Receipt|ConvertTo-Json -Compress))
  $Staged=@{}
  foreach ($Index in $Rewrite) {
    $Stage=$Directory+'/new-'+$Index+'.json';RecoveryBytes $Stage ($Utf8.GetBytes($Payloads[$Index]));$Staged[$Index]=$Stage
  }
  # Recheck every preimage after all backups, before replacing either service file.
  foreach ($State in $States) {
    $Now=WorkflowServiceJsonState $State.relative
    if ($Now.state -cne $State.state -or $Now.sha256 -cne $State.sha256) { throw ('Service JSON changed during repair: '+$State.relative+'; backups: '+$ManifestRelative) }
  }
  $Applied=[Collections.Generic.List[int]]::new()
  try {
    foreach ($Index in $Rewrite) {
      [IO.File]::Move((ProjectPath $Staged[$Index]),(ProjectPath $States[$Index].relative),$true)
      $Applied.Add($Index)
      $Actual=[IO.File]::ReadAllBytes((ProjectPath $States[$Index].relative))
      if ([Convert]::ToBase64String($Actual) -cne [Convert]::ToBase64String($Utf8.GetBytes($Payloads[$Index]))) { throw 'Repaired service JSON differs from its staged bytes.' }
    }
  } catch {
    $Failure=$_.Exception.Message;$Rollback=[Collections.Generic.List[string]]::new()
    for ($I=$Applied.Count-1;$I -ge 0;$I--) {
      $Index=$Applied[$I]
      try {
        if ($States[$Index].state -eq 'missing') { [IO.File]::Delete((ProjectPath $States[$Index].relative)) }
        else {
          $Restored=$Directory+'/rollback-'+$Index+'.bin';RecoveryBytes $Restored $States[$Index].bytes
          [IO.File]::Move((ProjectPath $Restored),(ProjectPath $States[$Index].relative),$true)
          if ((Get-FileHash -LiteralPath (ProjectPath $States[$Index].relative) -Algorithm SHA256).Hash -cne $States[$Index].sha256) { throw 'Rollback SHA mismatch.' }
        }
      } catch { $Rollback.Add($States[$Index].relative+': '+$_.Exception.Message) }
    }
    throw ('Service JSON repair failed: '+$Failure+'; backups: '+$ManifestRelative+'; rollback errors: '+($Rollback -join '; '))
  }
  $Reply=[ordered]@{chat_id=$Chat;status='repaired';recovery_id=$RecoveryId;action_started=$false;repaired=@($Rewrite|ForEach-Object {$States[$_].relative});previous_request_quarantined=$Manifest.previous_request_quarantined;backup_manifest=$ManifestRelative;next_step='Review previous outputs, then stage a new explicit request; do not replay an old action automatically.'}
  SaveText ($Directory+'/completed.json') ($Reply|ConvertTo-Json -Depth 8)
  return [pscustomobject]$Reply
}
