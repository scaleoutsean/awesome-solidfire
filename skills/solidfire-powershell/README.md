# SolidFire PowerShell feedback provider

An interactive example for PowerShell 7.7, PSReadLine, and `SolidFire.Core`.
It registers a native feedback provider for two volume parameter-binding errors:
`-VolumID` followed by a positive integer, and a literal volume name passed to
`-VolumeID`. It handles `Get-SFVolume` and `Set-SFVolume`, not `New` or
failures after a command has reached the cluster.

```text
Binding error -> PowerShell feedback hint -> F12 at an empty prompt
              -> local cmdlet metadata + SolidFire MCP catalog
              -> optional read-only lookup -> draft -> y/N -> editable prompt
```

From the repository root, in an interactive `pwsh` console:

```powershell
# Install-Module SolidFire.Core -Scope CurrentUser  # If not already installed
Import-Module ./skills/solidfire-powershell/SolidFireFeedback.psm1
Enable-SolidFireFeedback
Get-SFVolume -VolumID 42
```

Press **F12** to review the draft. The default is **No**; **Yes** inserts
`Get-SFVolume -VolumeID 42` into PSReadLine without executing it. This example
uses F12 only if it isn't already bound. It doesn't need a cluster connection
to demonstrate the typo fix.

To opt into name lookup, use a single explicit connection:

```powershell
Disable-SolidFireFeedback
$global:sf = Connect-SFCluster -Target solidfire.example.net -Credential (Get-Credential)
Enable-SolidFireFeedback -AllowLiveLookup
Get-SFVolume -VolumeID 'demo-volume' -SFConnection $global:sf
```

F12 can replace `'demo-volume'` with its ID only if exactly one active volume
matches. Use the same explicit `-SFConnection $global:sf` syntax with
`Set-SFVolume`; the draft preserves the requested setting and never retries the
write. Review the connection and ID before running any draft. For a `Get` that
doesn't need an ID, `Get-SFVolume -Name 'demo-volume'` is also available.

The public [SolidFire MCP](https://github.com/scaleoutsean/solidfire-mcp-server)
endpoint only receives a fixed Element API method name (`ListVolumes` or
`ModifyVolume`), not the command line, errors, volume names, or credentials.
The optional live lookup uses the SDK's `Invoke-SFApi` with the fixed
`ListVolumes` method because the public MCP endpoint cannot query a cluster
and the local MCP server does not expose a name-to-ID lookup. It refuses
implicit connections, multiple connections, and commands with `-Target`.
The catalog describes Element 12.7; it does not verify the connected version.
There is no AI endpoint, and only supported binding errors trigger feedback.

Run `Disable-SolidFireFeedback` to unregister the provider and remove its key
binding.

## Alternative approach

Encouraged by this feature, I updated [SolidFire MCP Server](https://github.com/scaleoutsean/solidfire-mcp-server) to better work for this use case (in v1.4.0). While it's richer, due to the sensitivity of this approach, it requires `stdio` which our default approach does not.

If you're interested, consider the `stdio` version [SolidFireFeedback-stdio.psm1](./SolidFireFeedback-stdio.psm1).

The advanced script uses both: HTTP for the catalog and a locally spawned stdio server for fuzzy matching. Users don’t need to start that server themselves, but they do need Node, the built MCP server and its dependencies installed locally. You could install SolidFire MCP Server in a sandbox, if you wanted extra security.
