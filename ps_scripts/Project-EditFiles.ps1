param($Request)
. (Join-Path $PSScriptRoot 'Project-Common.ps1')
# Project extension for .NET text types; the canonical runtime remains unchanged.
function ProjectEditInput($Operation,[string]$Name) {
    $Input = [string](Field $Operation ($Name.Replace('_base64','_path')) '')
    if ($Input) {
        if (Field $Operation $Name '') { throw 'Choose a file or Base64 input, not both.' }
        $Source = ProjectPath $Input
        if ((Get-Item -LiteralPath $Source).Length -gt 32MB) { throw 'Text input exceeds 32 MiB.' }
        return $Utf8.GetString([IO.File]::ReadAllBytes($Source))
    }
    return $Utf8.GetString([Convert]::FromBase64String([string](Field $Operation $Name '')))
}
foreach ($Operation in @($Request.operations)) {
    $Relative = [string]$Operation.path
    $Extension = [IO.Path]::GetExtension($Relative)
    if ($Extension -notin @('.cs','.csproj','.props','.targets','.xaml','.axaml','.resx','.slnx')) { throw 'Only reviewed .NET text types are supported.' }
    if ([string](Field $Request 'root' 'project') -ne 'project' -or $Relative.Replace('\','/') -notlike 'v2rayN/*') { throw '.NET source edits are restricted to the application tree.' }
    $File = ActionFilePath $Request $Relative $true
    if ((WorkflowLockFile $File) -or (WorkflowJournalFile $File)) { throw 'Protected workflow file.' }
    $Encoding = [string](Field $Operation 'encoding' 'Utf8')
    $Eol = [string](Field $Operation 'eol' 'CRLF')
    if ($Eol -notin @('LF','CRLF')) { throw 'Supported EOL values: LF, CRLF.' }
    $Kind = [string]$Operation.kind
    if ($Kind -eq 'Create') {
        if (Test-Path -LiteralPath $File) { throw 'File exists.' }
        $Text = ProjectEditInput $Operation 'content_base64'
    } else {
        $Expected = [string](Field $Operation 'expected_sha256' '')
        if ($Expected -notmatch '^[A-Fa-f0-9]{64}$' -or (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -ine $Expected) { throw ('File version changed or expected_sha256 is missing: '+$Relative) }
        $Text = (TextEncoding $Encoding).GetString([IO.File]::ReadAllBytes($File))
        switch ($Kind) {
            'Overwrite' { $Text = ProjectEditInput $Operation 'content_base64' }
            'Append' { $Text += ProjectEditInput $Operation 'content_base64' }
            'Replace' {
                $Old = ProjectEditInput $Operation 'old_text_base64'
                if (-not $Old -or [regex]::Matches($Text,[regex]::Escape($Old)).Count -ne [int](Field $Operation 'expected_count' 1)) { throw 'Replacement count differs.' }
                $Text = $Text.Replace($Old,(ProjectEditInput $Operation 'new_text_base64'))
            }
            'ReplaceMany' {
                $Replacements = @(Field $Operation 'replacements' @())
                if (-not $Replacements.Count) { throw 'Exact replacements are required.' }
                foreach ($Replacement in $Replacements) {
                    if ((Field $Replacement 'old_text_path' '') -or (Field $Replacement 'new_text_path' '')) { throw 'Nested replacements accept Base64 text only.' }
                    $Old = ProjectEditInput $Replacement 'old_text_base64'
                    $Count = [int](Field $Replacement 'expected_count' 1)
                    if (-not $Old -or $Count -lt 1 -or [regex]::Matches($Text,[regex]::Escape($Old)).Count -ne $Count) { throw 'Replacement count differs.' }
                    $Text = $Text.Replace($Old,(ProjectEditInput $Replacement 'new_text_base64'))
                }
            }
            default { throw 'Supported .NET edit kinds: Create, Overwrite, Replace, ReplaceMany, Append.' }
        }
        [void](TextEncoding $Encoding).GetBytes($Text)
        BackupActionText $Request $Relative
    }
    $Text = $Text.Replace([string][char]13+[char]10,[string][char]10).Replace([string][char]13,[string][char]10)
    if ($Eol -eq 'CRLF') { $Text = $Text.Replace([string][char]10,[string][char]13+[char]10) }
    $Bytes = (TextEncoding $Encoding).GetBytes($Text)
    $Handle = OpenWorkflowFile $File ([IO.FileMode]::Create) ([IO.FileAccess]::Write) ([IO.FileShare]::Read) $Relative -RootName 'project'
    try { $Handle.Write($Bytes,0,$Bytes.Length) } finally { $Handle.Dispose() }
    Write-Output ('EDIT_OK '+$Relative)
}
