param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
$Relative = [string](Field $Request 'runtime_path' 'working_data/v_work/v2rayN')
if (-not (LocalDataPath $Relative)) { throw 'Runtime inspection is limited to working_data.' }
$Runtime = ProjectPath $Relative
if (-not (Test-Path -LiteralPath $Runtime -PathType Container)) { throw 'Runtime directory is missing.' }
$Receipt = ReadWorkflowText (ProjectPath ((DataPaths).component_data+'/build/replacement-receipt.json')) $Utf8 | ConvertFrom-Json
if ((Field $Receipt 'schema_version' 0) -ne 2) { throw 'A full publish receipt is required for comparison.' }
$Expected = @{}
foreach ($Record in $Receipt.files) { $Expected[$Record.path] = $Record }
$Inventory = [Collections.Generic.List[object]]::new()
$Directories = [Collections.Generic.Stack[string]]::new()
$Directories.Push($Runtime)
while ($Directories.Count) {
    foreach ($Item in Get-ChildItem -LiteralPath $Directories.Pop() -Force) {
        if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in runtime tree.' }
        if ($Item.PSIsContainer) { $Directories.Push($Item.FullName); continue }
        $Path = [IO.Path]::GetRelativePath($Runtime,$Item.FullName).Replace('\','/')
        $Hash = $null
        $Version = $null
        if ($Expected.ContainsKey($Path) -or $Item.Extension -in @('.dll','.exe','.pdb')) {
            $Hash = (Get-FileHash -LiteralPath $Item.FullName -Algorithm SHA256).Hash
            if ($Item.Extension -in @('.dll','.exe')) { $Version = [Diagnostics.FileVersionInfo]::GetVersionInfo($Item.FullName).FileVersion }
        }
        $Inventory.Add([pscustomobject]@{path=$Path;bytes=$Item.Length;sha256=$Hash;version=$Version})
    }
}
$Missing = @($Receipt.files | Where-Object { $_.path -notin $Inventory.path } | ForEach-Object path)
$Different = @($Inventory | Where-Object { $Expected.ContainsKey($_.path) -and $_.sha256 -cne $Expected[$_.path].sha256 } | ForEach-Object path)
$Matched = @($Inventory | Where-Object { $Expected.ContainsKey($_.path) -and $_.sha256 -ceq $Expected[$_.path].sha256 }).Count
$ExtraBinaries = @($Inventory | Where-Object { $_.path -notmatch '/' -and $_.path -match '\.(dll|exe|pdb)$' -and -not $Expected.ContainsKey($_.path) })
$RootFiles = @($Inventory | Where-Object { $_.path -notmatch '/' -and $_.path -notmatch '\.(dll|exe|pdb)$' } | Select-Object path,bytes)
$DirectorySummary = @($Inventory | Where-Object { $_.path -match '/' } | Group-Object { ($_.path -split '/')[0] } | ForEach-Object {
    [pscustomobject]@{name=$_.Name;files=$_.Count;bytes=($_.Group | Measure-Object bytes -Sum).Sum}
})
$ConfigSummary = [Collections.Generic.List[object]]::new()
$Configs = @($Inventory | Where-Object { $_.path -match '^binConfigs/[^/]+\.json$' })
function SafeTag($Value) {
    $Tag = [string]$Value
    if ($Tag -in @('tun','socks','http','mixed','proxy','direct','block','dns','dns-module','socks-in','http-in')) { return $Tag }
    if (-not $Tag) { return '' }
    return '<custom>'
}
foreach ($Entry in $Configs) {
    $Config = ReadWorkflowText (ProjectPath ($Relative+'/'+$Entry.path)) $Utf8 | ConvertFrom-Json -Depth 100
    $Inbounds = @((Field $Config 'inbounds' @()) | ForEach-Object {
        [pscustomobject]@{tag=(SafeTag (Field $_ 'tag'));protocol=(Field $_ 'protocol' (Field $_ 'type'));port=(Field $_ 'port' (Field $_ 'listen_port'));settings_name=(Field (Field $_ 'settings') 'name');gateway=(Field (Field $_ 'settings') 'gateway');interface_name=(Field $_ 'interface_name')}
    })
    $Outbounds = @((Field $Config 'outbounds' @()) | ForEach-Object {
        [pscustomobject]@{tag=(SafeTag (Field $_ 'tag'));protocol=(Field $_ 'protocol' (Field $_ 'type'))}
    })
    $Rules = [Collections.Generic.List[object]]::new()
    $Index = 0
    foreach ($Rule in @(Field (Field $Config 'routing' (Field $Config 'route')) 'rules' @())) {
        $Domains = @(Field $Rule 'domain' @())
        $Ips = @(Field $Rule 'ip' @())
        $Rules.Add([pscustomobject]@{
            index=$Index++;process=@(Field $Rule 'process' @());process_name=@(Field $Rule 'process_name' @())
            outbound=(SafeTag (Field $Rule 'outboundTag' (Field $Rule 'outbound')));port=(Field $Rule 'port');network=(Field $Rule 'network')
            inbound=@(Field $Rule 'inboundTag' @());domain_count=$Domains.Count;ip_count=$Ips.Count
            domain_categories=@($Domains | Where-Object { $_ -match '^geosite:' });ip_categories=@($Ips | Where-Object { $_ -match '^geoip:' })
            includes_reported_ip=('34.54.185.247' -in $Ips)
        })
    }
    $ConfigSummary.Add([pscustomobject]@{path=$Entry.path;inbounds=$Inbounds;outbounds=$Outbounds;rules=@($Rules.ToArray())})
}
$Logs = @($Inventory | Where-Object { $_.path -match '^guiLogs/[^/]+\.(txt|log)$' } | Sort-Object path -Descending | Select-Object -First 3)
$LogSummary = @($Logs | ForEach-Object {
    $LogPath = ProjectPath ($Relative+'/'+$_.path)
    if ($_.bytes -gt 30MB) { return [pscustomobject]@{path=$_.path;skipped='over 30 MiB'} }
    $LogText = ReadWorkflowText $LogPath $Utf8
    [pscustomobject]@{path=$_.path;process_lookup_errors=[regex]::Matches($LogText,'Unables? to find local process name').Count;tun_proxy=[regex]::Matches($LogText,'\[tun [-=>]+ proxy\]').Count;tun_block=[regex]::Matches($LogText,'\[tun [-=>]+ block\]').Count}
})
$Duplicates = @($Inventory | Where-Object { $_.path -match '/' -and $_.sha256 } | ForEach-Object {
    $Entry = $_
    $SameName = @($Receipt.files | Where-Object { $_.path -notmatch '/' -and [IO.Path]::GetFileName($_.path) -eq [IO.Path]::GetFileName($Entry.path) })
    foreach ($Other in $SameName) { [pscustomobject]@{path=$Entry.path;current_path=$Other.path;same_bytes=($Entry.sha256 -ceq $Other.sha256);version=$Entry.version;bytes=$Entry.bytes} }
})
$Report = [ordered]@{runtime=$Relative;file_count=$Inventory.Count;publish_files=@($Receipt.files).Count;matching=$Matched;missing=$Missing;different=$Different;extra_root_binaries=$ExtraBinaries;root_other_files=$RootFiles;directories=$DirectorySummary;duplicate_payload_names=$Duplicates;configs=@($ConfigSummary.ToArray());logs=$LogSummary;inventory=@($Inventory.ToArray())}
$ReportPath = (DataPaths).component_data+'/runtime_audit/'+[string]$Request.id+'.json'
SaveText $ReportPath ($Report|ConvertTo-Json -Depth 16)
$Report.Remove('inventory')
$Report.report=$ReportPath
Write-Output ($Report|ConvertTo-Json -Compress -Depth 16)
