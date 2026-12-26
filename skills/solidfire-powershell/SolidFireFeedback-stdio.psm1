#Requires -Version 7.7

using namespace System.Management.Automation.Language
using namespace System.Management.Automation.Subsystem

if (-not ('SolidFire.PowerShellExample.VolumeFeedback' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot VolumeFeedback.cs) -ErrorAction Stop
}

$script:provider = $null
$script:chord = 'F12'

function Get-VolumeCatalogEntry($Method) {
    try {
        # The SolidFire documentation Worker is stateless and returns JSON, not SSE.
        $request = @{
            jsonrpc = '2.0'
            id = 1
            method = 'tools/call'
            params = @{ name = 'get_api_method'; arguments = @{ method = $Method } }
        } | ConvertTo-Json -Depth 5 -Compress
        $reply = Invoke-RestMethod -Method Post -Uri 'https://solidfire.mcp.scaleoutsean.com/mcp' `
            -ContentType 'application/json' -Headers @{
                Accept = 'application/json, text/event-stream'
                'Mcp-Protocol-Version' = '2025-03-26'
            } -Body $request -ConnectionTimeoutSeconds 3 -OperationTimeoutSeconds 3 `
            -MaximumRedirection 0 -ErrorAction Stop
        if ($reply.id -ne 1 -or $reply.error -or $reply.result.isError) { return }
        $entry = $reply.result.content[0].text | ConvertFrom-Json -ErrorAction Stop
        if ($entry.method -ceq $Method -and $entry.entries.Count -gt 0) { $entry }
    }
    catch {
        # Catalog failure does not prevent a repair validated against local metadata.
    }
}

function Resolve-VolumeId($Command, [string]$Name) {
    $elements = $Command.CommandElements
    $parameters = @($elements | Where-Object { $_ -is [CommandParameterAst] })
    if ($parameters | Where-Object { 'Target'.StartsWith($_.ParameterName, 'OrdinalIgnoreCase') }) { return }
    $connections = @($parameters | Where-Object {
        'SFConnection'.StartsWith($_.ParameterName, 'OrdinalIgnoreCase')
    })
    if ($connections.Count -ne 1 -or $connections[0].ParameterName -ne 'SFConnection') { return }
    $parameter = $connections[0]
    $i = $elements.IndexOf($parameter) + 1
    if ($parameter.Argument -or $i -ge $elements.Count) { return }
    $argument = $elements[$i]
    if ($argument -isnot [VariableExpressionAst] -or
        $argument.VariablePath.UserPath -notmatch '^global:([a-zA-Z_][a-zA-Z0-9_]*)$') { return }

    $connection = Get-Variable -Name $Matches[1] -Scope Global -ValueOnly -ErrorAction Ignore
    $api = Get-Command SolidFire.Core\Invoke-SFApi -ErrorAction Ignore
    $single = @($connection)
    if ($single.Count -ne 1 -or -not $api -or -not $api.Parameters.ContainsKey('SFConnection') -or
        -not $api.Parameters['SFConnection'].ParameterType.GetElementType().IsInstanceOfType($single[0])) { return }

    $result = & $api -Method ListVolumes -Params @{ volumeName = $Name; volumeStatus = 'active'; limit = 2 } `
        -SFConnection $single[0] -ErrorAction Stop
    $volumes = @($result.volumes)
    $id = 0L
    if ($volumes.Count -eq 1 -and $volumes[0].name -ceq $Name -and
        [long]::TryParse([string]$volumes[0].volumeID, [ref]$id) -and $id -gt 0) {
        $id
    }
}

function Get-ParameterSuggestion([string]$CommandName, [string]$ParameterName) {
    $server = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../dist/stdio.js'))
    if (-not (Test-Path -LiteralPath $server -PathType Leaf)) {
        throw 'Local MCP server build not found. Run npm run build first.'
    }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = 'node'
    $start.ArgumentList.Add($server)
    $start.UseShellExecute = $false
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    $started = $false
    try {
        if (-not $process.Start()) { throw 'Could not start the local MCP server.' }
        $started = $true
        $stderr = $process.StandardError.ReadToEndAsync()
        $initialize = @{
            jsonrpc = '2.0'; id = 1; method = 'initialize'
            params = @{
                protocolVersion = '2025-03-26'
                capabilities = @{}
                clientInfo = @{ name = 'solidfire-volume-feedback'; version = '1.0' }
            }
        } | ConvertTo-Json -Depth 6 -Compress
        $process.StandardInput.WriteLine($initialize)
        $read = $process.StandardOutput.ReadLineAsync()
        if (-not $read.Wait(20000) -or -not $read.Result) { throw 'Local MCP initialization failed.' }
        $reply = $read.Result | ConvertFrom-Json -ErrorAction Stop
        if ($reply.id -ne 1 -or $reply.error -or -not $reply.result) { throw 'Local MCP initialization failed.' }
        $process.StandardInput.WriteLine('{"jsonrpc":"2.0","method":"notifications/initialized"}')
        $request = @{
            jsonrpc = '2.0'; id = 2; method = 'tools/call'
            params = @{
                name = 'suggest_powershell_parameter'
                arguments = @{ command = $CommandName; parameter = $ParameterName }
            }
        } | ConvertTo-Json -Depth 6 -Compress
        $process.StandardInput.WriteLine($request)
        $read = $process.StandardOutput.ReadLineAsync()
        if (-not $read.Wait(20000) -or -not $read.Result) { throw 'Local MCP matcher did not respond.' }
        $reply = $read.Result | ConvertFrom-Json -ErrorAction Stop
        if ($reply.id -ne 2 -or $reply.error -or $reply.result.isError) { throw 'Local MCP matcher failed.' }
        $result = $reply.result.content[0].text | ConvertFrom-Json -ErrorAction Stop
        $result.suggestion
    }
    finally {
        if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}

function Get-VolumeDraft($Command, [string]$Line) {
    $name = $Command.GetCommandName()
    $sdk = Get-Command $name -ErrorAction Ignore
    if ($sdk.ModuleName -ne 'SolidFire.Core' -or -not $sdk.Parameters.ContainsKey('VolumeID')) { return }

    $elements = $Command.CommandElements
    $parameters = @($elements | Where-Object { $_ -is [CommandParameterAst] })
    $unknown = @($parameters | Where-Object {
        $candidate = $_.ParameterName
        -not @($sdk.Parameters.Values | Where-Object {
            $_.Name.StartsWith($candidate, 'OrdinalIgnoreCase') -or
            @($_.Aliases | Where-Object { $_.StartsWith($candidate, 'OrdinalIgnoreCase') }).Count -gt 0
        }).Count
    })
    if ($unknown.Count -gt 1) { return }
    if ($unknown.Count -eq 1) {
        $parameter = $unknown[0]
    }
    else {
        $volumeParameters = @($parameters | Where-Object { $_.ParameterName -eq 'VolumeID' })
        if ($volumeParameters.Count -ne 1) { return }
        $parameter = $volumeParameters[0]
    }
    if ($parameter.Argument) { return }
    $i = $elements.IndexOf($parameter) + 1
    if ($i -ge $elements.Count) { return }
    $value = $elements[$i]
    $id = 0L
    $method = if ($name -eq 'Set-SFVolume') { 'ModifyVolume' } else { 'ListVolumes' }

    if ($unknown.Count -eq 1 -and $value -is [ConstantExpressionAst] -and
        [long]::TryParse($value.Extent.Text, [ref]$id) -and $id -gt 0) {
        if (@($parameters | Where-Object { 'VolumeID'.StartsWith($_.ParameterName, 'OrdinalIgnoreCase') }).Count) { return }
        try { $suggestion = Get-ParameterSuggestion $name $parameter.ParameterName }
        catch { Write-Host 'Local parameter matching failed; no correction was inserted.'; return }
        if ($suggestion -cne 'VolumeID') { return }
        $edit = $parameter.Extent
        $replacement = '-VolumeID'
    }
    elseif ($parameter.ParameterName -eq 'VolumeID' -and $value -is [StringConstantExpressionAst] -and
        $value.Value -cmatch '\A[A-Za-z][A-Za-z0-9._-]{0,127}\z') {
        if (-not $script:liveLookup) {
            Write-Host 'VolumeID needs a numeric ID. Live name lookup is disabled.'
            return
        }
        if (Get-VolumeCatalogEntry ListVolumes) { Write-Host 'Element 12.7 catalog: ListVolumes (read-only lookup).' }
        try { $id = Resolve-VolumeId $Command $value.Value }
        catch { Write-Host 'SolidFire lookup failed; no correction was inserted.'; return }
        if (-not $id) {
            Write-Host 'No unique active volume found, or no usable explicit -SFConnection $global:variable.'
            return
        }
        $edit = $value.Extent
        $replacement = [string]$id
    }
    else { return }

    if ($method -ne 'ListVolumes' -or $unknown.Count -eq 1) {
        if (Get-VolumeCatalogEntry $method) { Write-Host "Element 12.7 catalog: $method." }
    }
    $Line.Substring(0, $edit.StartOffset) + $replacement + $Line.Substring($edit.EndOffset)
}

function Enable-SolidFireFeedback {
    [CmdletBinding()]
    param([switch]$AllowLiveLookup)

    if ($script:provider) { throw 'SolidFire feedback is already enabled. Disable it before changing options.' }
    if ($Host.Name -ne 'ConsoleHost' -or [Console]::IsInputRedirected) {
        throw 'This example needs an interactive PowerShell ConsoleHost.'
    }
    Import-Module PSReadLine -ErrorAction Stop
    Import-Module SolidFire.Core -ErrorAction Stop
    if (Get-PSReadLineKeyHandler -Chord $script:chord) {
        throw "PSReadLine already has a binding for $script:chord."
    }

    $script:liveLookup = $AllowLiveLookup.IsPresent
    $provider = [SolidFire.PowerShellExample.VolumeFeedback]::new()
    [SubsystemManager]::RegisterSubsystem([SubsystemKind]::FeedbackProvider, $provider)
    try {
        Set-PSReadLineKeyHandler -Chord $script:chord -BriefDescription SolidFireVolumeRepair -ScriptBlock {
            $line = $null
            $cursor = 0
            [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
            if ($line) { return }
            $lastError = $global:Error[0]
            $history = Get-History -Count 1
            if (-not $history -or $lastError.InvocationInfo.HistoryId -ne $history.Id) { return }
            $command = [SolidFire.PowerShellExample.VolumeFeedback]::FindCommand($history.CommandLine, $lastError)
            if (-not $command) { return }

            [Console]::WriteLine()
            try {
                $draft = Get-VolumeDraft $command $history.CommandLine
                if ($draft) {
                    $choice = $Host.UI.PromptForChoice(
                        'SolidFire draft (not executed)', $draft,
                        [System.Management.Automation.Host.ChoiceDescription[]]@('&Yes', '&No'), 1)
                    if ($choice -eq 0) { [Microsoft.PowerShell.PSConsoleReadLine]::Insert($draft) }
                }
            }
            finally { [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt() }
        } -ErrorAction Stop
        $script:provider = $provider
    }
    catch {
        [SubsystemManager]::UnregisterSubsystem([SubsystemKind]::FeedbackProvider, $provider.Id)
        throw
    }
}

function Disable-SolidFireFeedback {
    if ($script:provider) {
        [SubsystemManager]::UnregisterSubsystem([SubsystemKind]::FeedbackProvider, $script:provider.Id)
        if ((Get-PSReadLineKeyHandler -Chord $script:chord).Function -eq 'SolidFireVolumeRepair') {
            Remove-PSReadLineKeyHandler -Chord $script:chord
        }
        $script:provider = $null
    }
}

$ExecutionContext.SessionState.Module.OnRemove = { Disable-SolidFireFeedback }
Export-ModuleMember -Function Enable-SolidFireFeedback, Disable-SolidFireFeedback
