. (Join-Path $PSScriptRoot 'Project-Common.ps1')
function V2RayNSettings {
    $Layout = ReadWorkflowText (ProjectPath 'project-layout.json') $Utf8 | ConvertFrom-Json
    return $Layout.v2rayn
}
function V2RayNConfiguration($Request) {
    $Name = [string](Field $Request 'configuration' 'Release')
    if ($Name -notin @('Debug','Release')) { throw 'configuration must be Debug or Release.' }
    return $Name
}
function V2RayNFiles([string[]]$Roots) {
    $Found = [Collections.Generic.List[string]]::new()
    $Queue = [Collections.Generic.Stack[string]]::new()
    foreach ($Relative in $Roots) { $Queue.Push((ProjectPath $Relative)) }
    while ($Queue.Count) {
        $Current = $Queue.Pop()
        if (Test-Path -LiteralPath $Current -PathType Leaf) {
            $Found.Add($Current.Substring($ProjectRoot.Length+1).Replace('\','/'))
            continue
        }
        foreach ($Item in Get-ChildItem -LiteralPath $Current -Force) {
            if ($Item.Name -in @('.git','.vs','bin','obj','TestResults')) { continue }
            if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in application inputs.' }
            if ($Item.PSIsContainer) { $Queue.Push($Item.FullName) }
            else { $Found.Add($Item.FullName.Substring($ProjectRoot.Length+1).Replace('\','/')) }
        }
    }
    return @($Found.ToArray() | Sort-Object -Unique)
}
function V2RayNInputs([string]$Action) {
    $Roots = @('v2rayN/ServiceLib','v2rayN/ServiceLib.UdpTest')
    $Roots += if ($Action -eq 'TestServiceLib') { 'v2rayN/ServiceLib.Tests' } else { 'v2rayN/v2rayN' }
    $Shared = @(Get-ChildItem -LiteralPath (ProjectPath 'v2rayN') -File | Where-Object Extension -in @('.props','.targets','.json','.config') | ForEach-Object { $_.FullName.Substring($ProjectRoot.Length+1).Replace('\','/') })
    return @(V2RayNFiles $Roots) + $Shared
}
function V2RayNDigest {
    $Lines = @(V2RayNFiles @('v2rayN') | ForEach-Object { $_ + '=' + (Get-FileHash -LiteralPath (ProjectPath $_) -Algorithm SHA256).Hash })
    $Hasher = [Security.Cryptography.SHA256]::Create()
    try { return [Convert]::ToHexString($Hasher.ComputeHash($Utf8.GetBytes(($Lines -join [char]10)))) }
    finally { $Hasher.Dispose() }
}
function V2RayNExternalPath($Request,[string]$RootField,[string]$PathField,[string]$Default) {
    $Root = [string](Field $Request $RootField 'legacy_workspace')
    return ActionFilePath ([pscustomobject]@{root=$Root}) ([string](Field $Request $PathField $Default))
}
function InvokeV2RayNTests($Request) {
    $Configuration = V2RayNConfiguration $Request
    $Settings = V2RayNSettings
    $Output = (DataPaths).component_data + '/tests/' + [string]$Request.id
    [void][IO.Directory]::CreateDirectory((ProjectPath $Output))
    $Arguments = @('test',(ProjectPath $Settings.test_project),'-c',$Configuration,'--nologo','--results-directory',(ProjectPath $Output),'--logger','trx;LogFileName=servicelib.trx')
    $NoRestore = Field $Request 'no_restore' $false
    if ($NoRestore -isnot [bool]) { throw 'no_restore must be Boolean.' }
    if ($NoRestore) { $Arguments += '--no-restore' }
    RunTool (ToolPath (LocalTools) 'dotnet') $Arguments $ProjectRoot 'servicelib-tests' @{} @(0) 900
}
function InvokeV2RayNBuild($Request) {
    $Settings = V2RayNSettings
    $Skip = Field $Request 'skip_build' $false
    if ($Skip -isnot [bool]) { throw 'skip_build must be Boolean.' }
    $Digest = V2RayNDigest
    $Receipt = (DataPaths).component_data + '/build/replacement-receipt.json'
    $Build = ProjectPath ('v2rayN/v2rayN/bin/Release/' + $Settings.framework)
    $Names = @('v2rayN.exe','v2rayN.dll','ServiceLib.dll')
    if ($Skip) {
        $Previous = ReadWorkflowText (ProjectPath $Receipt) $Utf8 | ConvertFrom-Json
        if ($Previous.source_sha256 -ne $Digest) { throw 'Source differs from the previous verified build; rebuild first.' }
        foreach ($Name in $Names) {
            if ((Get-FileHash -LiteralPath (Join-Path $Build $Name) -Algorithm SHA256).Hash -ne $Previous.artifacts.$Name) { throw 'Existing build artifacts changed; rebuild first.' }
        }
    } else {
        RunTool (ToolPath (LocalTools) 'dotnet') @('build',(ProjectPath $Settings.application_project),'-c','Release','-p:EnableWindowsTargeting=true','--nologo') $ProjectRoot 'v2rayn-release' @{} @(0) 900
    }
    foreach ($Name in $Names) { if (-not (Test-Path -LiteralPath (Join-Path $Build $Name) -PathType Leaf)) { throw ('Missing build artifact: '+$Name) } }
    if ((V2RayNDigest) -ne $Digest) { throw 'Application sources changed during build.' }
    $Relative = [string]$Settings.replacement_output
    $Output = ProjectPath $Relative
    $Data = (ProjectPath ([string](DataPaths).component_data)).TrimEnd('\') + '\'
    if (-not (LocalDataPath $Relative) -or -not $Output.StartsWith($Data,[StringComparison]::OrdinalIgnoreCase)) { throw 'Replacement output must remain inside component working_data.' }
    if (Test-Path -LiteralPath $Output) { Remove-Item -LiteralPath $Output -Recurse -Force }
    [void][IO.Directory]::CreateDirectory($Output)
    $Hashes = [ordered]@{}
    foreach ($Name in $Names) {
        $Source = Join-Path $Build $Name
        [IO.File]::Copy($Source,(Join-Path $Output $Name),$false)
        $Hashes[$Name] = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash
    }
    foreach ($Name in @('agent_v','hwid')) {
        $Source = ProjectPath $Name
        if (Test-Path -LiteralPath $Source -PathType Leaf) { [IO.File]::Copy($Source,(Join-Path $Output $Name),$false) }
    }
    $Result = [ordered]@{source_sha256=$Digest;artifacts=$Hashes;output=$Relative;configuration='Release'}
    SaveText $Receipt ($Result|ConvertTo-Json -Depth 6)
    Write-Output ('REPLACEMENT_BINS_OK '+$Relative)
}
function V2RayNCanonical($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [pscustomobject]) {
        $Object = [ordered]@{}
        foreach ($Property in $Value.PSObject.Properties | Sort-Object Name) { $Object[$Property.Name] = V2RayNCanonical $Property.Value }
        return $Object
    }
    if ($Value -is [Collections.IDictionary]) {
        $Object = [ordered]@{}
        foreach ($Key in $Value.Keys | Sort-Object) { $Object[$Key] = V2RayNCanonical $Value[$Key] }
        return $Object
    }
    if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) { return ,@($Value | ForEach-Object { V2RayNCanonical $_ }) }
    return $Value
}
function InvokeV2RayNCompare($Request) {
    $Reference = V2RayNExternalPath $Request 'reference_root' 'reference_path' 'examples/xkeen_sets'
    $Actual = V2RayNExternalPath $Request 'actual_root' 'actual_path' 'examples/xkeen_sets_new'
    foreach ($Directory in @($Reference,$Actual)) { if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { throw 'Comparison directory is missing.' } }
    $Maps = @()
    $RootNames = @([string](Field $Request 'reference_root' 'legacy_workspace'),[string](Field $Request 'actual_root' 'legacy_workspace'))
    $DirectoryIndex = 0
    foreach ($Directory in @($Reference,$Actual)) {
        $RootName = $RootNames[$DirectoryIndex++]
        $Map = @{}
        foreach ($File in Get-ChildItem -LiteralPath $Directory -Recurse -File) {
            if ($File.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in comparison input.' }
            $Relative = [IO.Path]::GetRelativePath($Directory,$File.FullName).Replace('\','/')
            $Text = ReadWorkflowText $File.FullName $Utf8 $RootName
            if ($File.Extension -ieq '.json') { $Text = V2RayNCanonical ($Text|ConvertFrom-Json -Depth 100) | ConvertTo-Json -Depth 100 -Compress }
            else { $Text = $Text.Replace(([string][char]13+[char]10),[string][char]10).TrimEnd() }
            $Map[$Relative] = $Text
        }
        $Maps += ,$Map
    }
    $Missing = @($Maps[0].Keys | Where-Object { -not $Maps[1].ContainsKey($_) } | Sort-Object)
    $Extra = @($Maps[1].Keys | Where-Object { -not $Maps[0].ContainsKey($_) } | Sort-Object)
    $Different = @($Maps[0].Keys | Where-Object { $Maps[1].ContainsKey($_) -and $Maps[0][$_] -cne $Maps[1][$_] } | Sort-Object)
    $Result = [ordered]@{equal=($Missing.Count+$Extra.Count+$Different.Count -eq 0);reference_files=$Maps[0].Count;actual_files=$Maps[1].Count;missing=$Missing;extra=$Extra;different=$Different}
    SaveText (SessionTempPath 'scratch/xkeen-comparison.json') ($Result|ConvertTo-Json -Depth 5)
    Write-Output ($Result|ConvertTo-Json -Compress -Depth 5)
    if (-not $Result.equal) { throw 'XKeen sets differ; inspect the comparison result.' }
}
function InvokeV2RayNFind($Request) {
    $Pattern = [string](Field $Request 'pattern' 'agent_v|AgentVSubscriptionService|tundelay|TunStartObservationSeconds|XKeenExportService')
    if (-not $Pattern -or $Pattern.Length -gt 512) { throw 'Provide a pattern of 1..512 characters.' }
    RunTool (ToolPath (LocalTools) 'rg') @('-n','-S','--glob','!**/bin/**','--glob','!**/obj/**',$Pattern,'v2rayN/ServiceLib','v2rayN/v2rayN','v2rayN/v2rayN.Desktop','project_items/v2rayn/docs','.github') $ProjectRoot 'custom-source-changes' @{} @(0,1) 60
    . (Join-Path $PSScriptRoot 'Git-Common.ps1')
    Write-Output (GitResult @('log','--all','--oneline','-G',$Pattern,'-30')).stdout
}
function InvokeV2RayNRuntimeLog($Request) {
    $Directory = V2RayNExternalPath $Request 'runtime_root' 'runtime_path' '.'
    $Logs = Join-Path $Directory 'guiLogs'
    $File = Get-ChildItem -LiteralPath $Logs -Filter '*.txt' -File | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
    if ($null -eq $File) { throw 'No runtime text log found.' }
    $Count = [int](Field $Request 'last' 200)
    if ($Count -lt 1 -or $Count -gt 10000) { throw 'last must be 1..10000.' }
    if ($File.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in runtime log.' }
    $Lines = (ReadWorkflowText $File.FullName $Utf8 ([string](Field $Request 'runtime_root' 'legacy_workspace'))) -split '\r?\n'
    $Pattern = [string](Field $Request 'pattern' '')
    if ($Pattern) { $Lines = @($Lines | Select-String -Pattern $Pattern | ForEach-Object Line) }
    $Lines | Select-Object -Last $Count
}
