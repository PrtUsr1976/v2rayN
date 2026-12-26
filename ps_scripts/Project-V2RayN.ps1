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
    $Arguments = @('test','--project',(ProjectPath $Settings.test_project),'-c',$Configuration,'--results-directory',(ProjectPath $Output))
    $NoRestore = Field $Request 'no_restore' $false
    if ($NoRestore -isnot [bool]) { throw 'no_restore must be Boolean.' }
    if ($NoRestore) { $Arguments += '--no-restore' }
    $Arguments += @('--','--report-trx')
    RunTool (ToolPath (LocalTools) 'dotnet') $Arguments $ProjectRoot 'servicelib-tests' @{} @(0) 900
}
function V2RayNDelivery {
    $Name = [string](Field (V2RayNSettings) 'replacement_delivery_root' '')
    if (-not $Name) { return $null }
    $Profile = Field (Field (LocalTools) 'file_roots') $Name
    if (-not (Field $Profile 'ready' $false)) { return $null }
    return FileRoot ([pscustomobject]@{root=$Name}) $true
}
function V2RayNDeliveryPlan($Records,$Previous,[string]$Destination) {
    $PriorFiles = @{}
    $BaselineKnown = $false
    if ($null -ne $Previous -and (Field $Previous 'schema_version' 0) -eq 2 -and (Field $Previous 'delivery' '') -ieq $Destination) {
        $OldFiles = @(Field $Previous 'files' @())
        $Verified = (Field $Previous 'delivery_verified' $false) -eq $true
        # Migrate the previous successful full delivery without relying on newbins.
        if (-not $Verified) { $Verified = $OldFiles.Count -gt 0 -and (Field $Previous 'delivered_files' -1) -eq $OldFiles.Count }
        if ($Verified) {
            foreach ($File in $OldFiles) {
                if ($File.sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or $PriorFiles.ContainsKey($File.path)) { throw 'Invalid previous delivery receipt.' }
                $PriorFiles[$File.path] = $File.sha256
            }
            $BaselineKnown = $true
        }
    }
    $CurrentFiles = @{}
    $Selected = [Collections.Generic.List[object]]::new()
    $New = [Collections.Generic.List[string]]::new()
    $Changed = [Collections.Generic.List[string]]::new()
    foreach ($File in $Records) {
        $CurrentFiles[$File.path] = $true
        if (-not $PriorFiles.ContainsKey($File.path)) { $New.Add($File.path); $Selected.Add($File) }
        elseif ($File.sha256 -ine $PriorFiles[$File.path]) { $Changed.Add($File.path); $Selected.Add($File) }
    }
    $Removed = @($PriorFiles.Keys | Where-Object { -not $CurrentFiles.ContainsKey($_) } | Sort-Object)
    return [pscustomobject]@{files=@($Selected.ToArray());new_files=@($New.ToArray());changed_files=@($Changed.ToArray());removed_files=$Removed;baseline_known=$BaselineKnown}
}
function InvokeV2RayNBuild($Request) {
    $Settings = V2RayNSettings
    $Skip = Field $Request 'skip_build' $false
    if ($Skip -isnot [bool]) { throw 'skip_build must be Boolean.' }
    $Digest = V2RayNDigest
    $Receipt = (DataPaths).component_data + '/build/replacement-receipt.json'
    $Previous = $null
    if (Test-Path -LiteralPath (ProjectPath $Receipt) -PathType Leaf) { $Previous = ReadWorkflowText (ProjectPath $Receipt) $Utf8 | ConvertFrom-Json }
    $Base = [string]$Settings.replacement_output
    $Data = (ProjectPath ([string](DataPaths).component_data)).TrimEnd('\') + '\'
    if (-not (LocalDataPath $Base) -or -not (ProjectPath $Base).StartsWith($Data,[StringComparison]::OrdinalIgnoreCase)) { throw 'Replacement output must remain inside component working_data.' }
    if ($Skip) {
        if ((Field $Previous 'schema_version' 0) -ne 2 -or $Previous.source_sha256 -ne $Digest) { throw 'A complete publish receipt for the current sources is required; rebuild first.' }
        $Relative = [string]$Previous.output
        if (-not $Relative.StartsWith($Base+'/',[StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid publish receipt path.' }
        $Output = ProjectPath $Relative
    } else {
        $Relative = $Base + '/' + [string]$Request.id
        $Output = ProjectPath $Relative
        if (Test-Path -LiteralPath $Output) { throw 'Publish directory already exists; use a new request ID.' }
        [void][IO.Directory]::CreateDirectory($Output)
        $Arguments = @('publish',(ProjectPath $Settings.application_project),'-c','Release','-r','win-x64','--self-contained','false','-p:PublishSingleFile=false','-p:EnableWindowsTargeting=true','--nologo','-o',$Output)
        RunTool (ToolPath (LocalTools) 'dotnet') $Arguments $ProjectRoot 'v2rayn-publish' @{} @(0) 900
        $UpdaterProject = ProjectPath 'v2rayN/AmazTool/AmazTool.csproj'
        $UpdaterArguments = @('publish',$UpdaterProject,'-c','Release','-r','win-x64','--self-contained','false','-p:PublishSingleFile=false','--nologo','-o',$Output)
        RunTool (ToolPath (LocalTools) 'dotnet') $UpdaterArguments $ProjectRoot 'amaztool-publish' @{} @(0) 900
    }
    $Files = @(Get-ChildItem -LiteralPath $Output -Recurse -Force | Sort-Object FullName)
    if (@($Files | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) { throw 'Reparse point in publish output.' }
    $Records = @($Files | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
        $Name = [IO.Path]::GetRelativePath($Output,$_.FullName).Replace('\','/')
        if ($Name -match '(^|/)(hwid|agent_v|guiConfigs|guiLogs|xkeen_sets\.ini)(/|$)') { throw ('Private/runtime file in publish output: '+$Name) }
        [pscustomobject]@{path=$Name;bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}
    })
    foreach ($Name in @('v2rayN.exe','v2rayN.dll','ServiceLib.dll','v2rayN.deps.json','v2rayN.runtimeconfig.json','AmazTool.exe','AmazTool.dll','AmazTool.deps.json','AmazTool.runtimeconfig.json')) {
        if ($Name -notin $Records.path) { throw ('Missing publish artifact: '+$Name) }
    }
    if ($Skip) {
        if ($Records.Count -ne @($Previous.files).Count) { throw 'Publish file set changed; rebuild first.' }
        foreach ($Record in $Records) {
            $Prior = @($Previous.files | Where-Object path -CEQ $Record.path)
            if ($Prior.Count -ne 1 -or $Prior[0].sha256 -cne $Record.sha256) { throw ('Publish artifact changed: '+$Record.path) }
        }
    }
    if ((V2RayNDigest) -ne $Digest) { throw 'Application sources changed during publish.' }
    $Delivery = V2RayNDelivery
    $Plan = $null
    if ($null -ne $Delivery) {
        $Plan = V2RayNDeliveryPlan $Records $Previous $Delivery.path
        $DestinationRequest = [pscustomobject]@{root=$Delivery.name}
        foreach ($Record in $Plan.files) { [void](ActionFilePath $DestinationRequest $Record.path $true) }
        if ($Plan.files.Count -gt 0 -or $Plan.removed_files.Count -gt 0) { [void](ActionFilePath $DestinationRequest 'replacement-manifest.json' $true) }
        foreach ($Record in $Plan.files) {
            $Destination = ActionFilePath $DestinationRequest $Record.path $true
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Destination))
            [IO.File]::Copy((Join-Path $Output $Record.path),$Destination,$true)
            if ((Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash -cne $Record.sha256) { throw ('Delivery hash mismatch: '+$Record.path) }
        }
        if ($Plan.files.Count -gt 0 -or $Plan.removed_files.Count -gt 0) {
            $DeltaManifest = [ordered]@{schema_version=1;mode='delta';source_sha256=$Digest;publish_files=$Records.Count;files=$Plan.files;new_files=$Plan.new_files;changed_files=$Plan.changed_files;removed_files=$Plan.removed_files}
            SaveActionText $DestinationRequest 'replacement-manifest.json' ($DeltaManifest|ConvertTo-Json -Depth 8)
        }
    }
    $Result = [ordered]@{schema_version=2;source_sha256=$Digest;output=$Relative;configuration='Release';runtime='win-x64';self_contained=$false;files=$Records;delivery=$(if ($null -ne $Delivery) { $Delivery.path } else { $null });delivery_mode='delta';delivery_verified=($null -ne $Delivery);delivered_files=$(if ($null -ne $Plan) { $Plan.files.Count } else { 0 });new_files=$(if ($null -ne $Plan) { $Plan.new_files } else { @() });changed_files=$(if ($null -ne $Plan) { $Plan.changed_files } else { @() });removed_files=$(if ($null -ne $Plan) { $Plan.removed_files } else { @() })}
    # The complete baseline is kept outside the user-cleared delivery directory.
    SaveText $Receipt ($Result|ConvertTo-Json -Depth 8)
    $Summary = [ordered]@{output=$Relative;publish_files=$Records.Count;delivery=$Result.delivery;delivery_mode='delta';baseline_known=$(if ($null -ne $Plan) { $Plan.baseline_known } else { $false });delivered_files=$Result.delivered_files;new_files=$Result.new_files;changed_files=$Result.changed_files;removed_files=$Result.removed_files}
    Write-Output ('REPLACEMENT_BINS_OK '+($Summary|ConvertTo-Json -Compress -Depth 8))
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
