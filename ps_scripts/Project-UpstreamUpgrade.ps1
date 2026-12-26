param($Request)
. (Join-Path $PSScriptRoot 'Project-Git.ps1')
$Operation = [string](Field $Request 'operation' 'Inspect')
if ($Operation -notin @('Inspect','CreateBranch','Fetch','Merge','Diff','InspectRouter')) { throw 'Unsupported upstream upgrade operation.' }
$TargetBranch = 'v7_25_6'
$TargetRef = 'refs/remotes/upstream-review/7.25.6'
$TargetCommit = '1883178b5f1e222b6c6db2782e7a3d989b7cc18f'
$OriginalHead = '6cc020761c98460048fa461907ab056526e3b1b6'
$OriginalBase = 'fd2c9422'
AssertGitRoot
function AssertUpgradeBranch {
    if ((GitResult @('branch','--show-current')).stdout.Trim() -ne $TargetBranch) { throw 'The v7_25_6 branch is required.' }
}
switch ($Operation) {
    'InspectRouter' {
        $Root = ProjectPath 'working_data/xkeen2_1_conf'
        if (-not (Test-Path -LiteralPath $Root -PathType Container)) { throw 'The supplied router configuration directory does not exist.' }
        $Files = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter '*.json')
        foreach ($File in $Files) {
            if ($File.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Router config reparse points are not supported.' }
            $Text = ReadWorkflowText $File.FullName $Utf8
            try { $Config = $Text | ConvertFrom-Json -Depth 100 } catch {
                Write-Output ([ordered]@{file=[IO.Path]::GetRelativePath($Root,$File.FullName);valid_json=$false}|ConvertTo-Json -Compress)
                continue
            }
            $Outbounds = @()
            $Index = 0
            foreach ($Outbound in @(Field $Config 'outbounds' @())) {
                if ($null -eq $Outbound) { continue }
                $Settings = Field $Outbound 'settings'
                $Stream = Field $Outbound 'streamSettings'
                $Tls = Field $Stream 'tlsSettings'
                $Outbounds += [ordered]@{
                    index=$Index++
                    protocol=[string](Field $Outbound 'protocol' '')
                    settings_keys=$(if ($null -eq $Settings) { @() } else { @($Settings.PSObject.Properties | ForEach-Object Name) })
                    legacy_vnext=($null -ne (Field $Settings 'vnext'))
                    legacy_servers=($null -ne (Field $Settings 'servers'))
                    transport=[string](Field $Stream 'network' '')
                    security=[string](Field $Stream 'security' '')
                    allow_insecure=((Field $Tls 'allowInsecure' $false) -eq $true)
                }
            }
            Write-Output ([ordered]@{file=[IO.Path]::GetRelativePath($Root,$File.FullName);valid_json=$true;sha256=(Get-FileHash -LiteralPath $File.FullName -Algorithm SHA256).Hash;outbounds=$Outbounds}|ConvertTo-Json -Depth 8 -Compress)
        }
        Write-Output ('ROUTER_CONFIG_FILES='+$Files.Count)
    }
    'Inspect' {
        Write-Output ('HEAD='+(GitResult @('rev-parse','HEAD')).stdout.Trim())
        Write-Output ('BRANCH='+(GitResult @('branch','--show-current')).stdout.Trim())
        Write-Output (GitResult @('log','--oneline',($OriginalBase+'..HEAD'))).stdout
        Write-Output (GitResult @('diff','--name-status',$OriginalBase,'HEAD')).stdout
        Write-Output (GitResult @('diff','--name-only','--diff-filter=U')).stdout
        Write-Output (GitResult @('status','--short','--branch','--untracked-files=all')).stdout
    }
    'CreateBranch' {
        if ((GitResult @('rev-parse','HEAD')).stdout.Trim() -ne $OriginalHead -or (GitResult @('branch','--show-current')).stdout.Trim() -ne 'subs-modify') { throw 'Unexpected starting branch or HEAD; inspect before creating a branch.' }
        if ((GitResult @('diff','--cached','--name-only')).stdout.Trim()) { throw 'Unexpected staged changes.' }
        Write-Output (GitResult @('switch','-c',$TargetBranch)).stderr
        Write-Output (GitResult @('status','--short','--branch','--untracked-files=all')).stdout
    }
    'Fetch' {
        AssertUpgradeBranch
        $Cache = ProjectPath 'working_data/upstream/v2rayN'
        if ((GitResult @('-C',$Cache,'rev-parse','7.25.6^{commit}')).stdout.Trim() -ne $TargetCommit) { throw 'The cached upstream tag differs from the reviewed commit.' }
        Write-Output (GitResult @('fetch','--no-tags',$Cache,('refs/tags/7.25.6:'+$TargetRef))).stderr
        if ((GitResult @('rev-parse',$TargetRef)).stdout.Trim() -ne $TargetCommit) { throw 'Imported upstream commit mismatch.' }
        Write-Output ('UPSTREAM_7_25_6_IMPORTED='+$TargetCommit)
    }
    'Merge' {
        AssertUpgradeBranch
        if ((GitResult @('status','--porcelain')).stdout.Trim()) { throw 'Commit the reviewed checkpoint before merging upstream.' }
        if ((GitResult @('rev-parse',$TargetRef)).stdout.Trim() -ne $TargetCommit) { throw 'Upstream ref mismatch.' }
        $Result = GitResult @('merge','--no-commit','--no-ff',$TargetRef) @(0,1)
        Write-Output ($Result.stdout+$Result.stderr)
        Write-Output ('MERGE_EXIT='+$Result.code)
        Write-Output (GitResult @('diff','--name-only','--diff-filter=U')).stdout
    }
    'Diff' {
        $Path = [string](Field $Request 'path' '')
        AssertProjectGitPaths ([pscustomobject]@{paths=@($Path)})
        if (-not $Path) { throw 'One reviewed source path is required.' }
        $Comparison = [string](Field $Request 'comparison' 'Custom')
        switch ($Comparison) {
            'Custom' { $Arguments = @('diff',$OriginalBase,$OriginalHead,'--',$Path) }
            'Upstream' { $Arguments = @('diff',$OriginalBase,$TargetRef,'--',$Path) }
            'Integrated' { $Arguments = @('diff',$TargetRef,'--',$Path) }
            default { throw 'Unsupported comparison.' }
        }
        Write-Output (GitResult $Arguments).stdout
    }
}
