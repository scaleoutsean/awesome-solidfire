#!/usr/bin/env pwsh

###############################################################################
# Synopsis:                                                                   #
# Script for parallel Backup of SolidFire volumes to S3-compatible storage:   #
# v1 parallelizes per cluster, v2 parallelizes per each SolidFire storage node#
# making it possible to backup at full speed. v3 adds InfluxDB monitoring.    #
#                                                                             #
# NOTES:                                                                      #
# - In SolidFire 12.3 per-node maximum for bulk volume jobs is 8,             #
#   but if you expect to restore or perform on-demand backups while the script#
#   is running, limit parallel jobs to 7 or 6 jobs per SolidFire storage node #
# - Each invocation backs up $backupList once. Schedule it for recurring runs. #
# - The node map is a point-in-time view. Volume moves and external bulk jobs #
#   can change the available capacity after it is checked.                    #
# - If you can take a quiesced snapshot before backup, set useLastSnap to     #
#     $True to get app-consistent (rather than crash-consistent) backup in S3 #
# - For added security sign your script, move creds out and run from a secure #
#   Windows workstation connected only to SolidFire Management Network        #
# - More (please manually reassemble the URL or use a search engine):         #
#   https://scaleoutsean.github.io/2021/06/22/solidfire-backup-and-cloning-   #
#   with-per-storage-node-queues.html                                         #
#                                                                             #
# Author: @scaleoutSean                                                       #
# https://github.com/scaleoutsean/awesome-solidfire                           #
# License: the MIT License                                                    #
###############################################################################

$ErrorActionPreference = 'Stop'

# Install-Module SolidFire.Core to use PowerShell 7
Import-Module SolidFire.Core -ErrorAction Stop

# Optional: temporarily apply a higher QoS policy to volumes that use a policy.
# See https://scaleoutsean.github.io/2020/11/28/powershell-set-sfqosexception.html
$QoSBackupPolicyId = 0 # Set a policy ID to enable QoS exceptions.
if ($QoSBackupPolicyId) {
    Import-Module (Join-Path $PSScriptRoot 'set-sfqosexception.psm1') -ErrorAction Stop
}

# Edit connection details
$null = Connect-SFCluster 192.168.1.30 -Username admin -Password admin -ErrorAction Stop

# With NetApp StorageGRID, you could create a WORM ILM policy to
# auto-expire old backups (SolidFire has no awareness how many there are)
# but also to prevent deletion of existing backups.
# Versioning with ILM can also be used to keep multiple versions of backups.
$s3AccessKey = "AAAAAAAAAA"
$s3SecretKey = "BBBBBBBBBB"
$s3Bucket = "solidfire-native-backup"
$s3Endpoint = "storagegrid.netapp.com:18443"

# Parallel bulk jobs per storage node (supported maximum is 8).
[ValidateRange(1, 8)][int]$parallel = 6

# List of volumes to back up (by SolidFire Volume ID).
$backupList = @(150, 151, 152, 153, 154, 155, 156, 157, 158, 159)

# Use the newest matching snapshot, or let SolidFire take a temporary snapshot.
$useLastSnap = $False
$snapString = "backup-to-s3"

# InfluxDB 3 Core HTTPS destination. Leave the host empty to disable monitoring.
# Set INFLUXDB3_AUTH_TOKEN in the environment to a token with write access.
$influxDbHost = ""
$influxDbPort = "8181"
$influxDbName = "monitoring"

$influxDbToken = $null
if ($influxDbHost) {
    if ([string]::IsNullOrWhiteSpace($influxDbName)) {
        Write-Warning "InfluxDB monitoring is disabled: set the database name."
    }
    elseif ([string]::IsNullOrWhiteSpace($env:INFLUXDB3_AUTH_TOKEN)) {
        Write-Warning "InfluxDB monitoring is disabled: set INFLUXDB3_AUTH_TOKEN."
    }
    else {
        $influxDbToken = ConvertTo-SecureString $env:INFLUXDB3_AUTH_TOKEN -AsPlainText
    }
}

function GetUtcDate {
    return [Xml.XmlConvert]::ToString((Get-Date), [Xml.XmlDateTimeSerializationMode]::Utc)
}

function GetVolToNodeMapping {
    $res = Invoke-SFApi -Method GetReport -Params @{ reportName = "slices.json" } -ErrorAction Stop
    $mapping = @{}
    $service = @{}
    foreach ($p2n in $res.services) { $service.Add([string]$p2n.serviceID, [string]$p2n.nodeID) }
    foreach ($v in $res.slices) {
        if ($service.ContainsKey([string]$v.primary)) {
            $mapping.Add([string]$v.volumeID, $service[[string]$v.primary])
        }
    }
    return $mapping
}

function GetCurrentJob {
    param ([hashtable]$Mapping, [hashtable]$Pending)

    $currentJob = @{}
    $listedKeys = @{}
    foreach ($node in $Mapping.Values) { $currentJob[$node] = 0 }
    foreach ($job in (Get-SFBulkVolumeJob -ErrorAction Stop)) {
        if ($null -eq $job -or $job.Status -in 'complete', 'failed') { continue }
        $node = $Mapping[[string]$job.SrcVolumeID]
        if ($null -eq $node) {
            throw "Cannot count active bulk jobs: no storage node found for volume $($job.SrcVolumeID)."
        }
        $currentJob[$node]++
        if ($job.Key) { $listedKeys[$job.Key] = $true }
    }
    # A submitted job may not yet appear in the cluster's job list.
    foreach ($job in $Pending.Values) {
        if (-not $job.Key -or -not $listedKeys.ContainsKey($job.Key)) {
            $currentJob[$job.Node]++
        }
    }
    return $currentJob
}

function Send-InfluxDbData {
    param ([int]$VolumeId, [int]$Status)

    if ($null -eq $influxDbToken) { return }

    $url = "https://${influxDbHost}:${influxDbPort}/api/v3/write_lp?db=$([uri]::EscapeDataString($influxDbName))&precision=second"
    $clusterTag = ([string]$sfClusterInfo.UniqueID).Replace('\', '\\').Replace(' ', '\ ').Replace(',', '\,').Replace('=', '\=')
    $payload = "backup,cluster=$clusterTag,volId=$VolumeId status=${Status}i"
    try {
        $response = Invoke-WebRequest -Uri $url -Body $payload -Method Post `
            -Authentication Bearer -Token $influxDbToken -ContentType 'text/plain; charset=utf-8' `
            -TimeoutSec 10 -MaximumRedirection 0 -SkipHttpErrorCheck -ErrorAction Stop
        if ($response.StatusCode -ne 204) {
            Write-Warning "Could not send InfluxDB status for volume ${VolumeId}: HTTP $($response.StatusCode) (expected 204)."
        }
    }
    catch {
        Write-Warning "Could not send InfluxDB status for volume ${VolumeId}: $($_.Exception.Message)"
    }
}

$sfClusterInfo = Get-SFClusterInfo -ErrorAction Stop
$vid2nid = GetVolToNodeMapping
$queues = @{}
$pending = @{}
$backupSuccess = [System.Collections.Generic.List[int]]::new()
$backupFail = [System.Collections.Generic.List[int]]::new()
$jobRemaining = 0

foreach ($volumeId in ($backupList | Select-Object -Unique)) {
    $node = $vid2nid[[string]$volumeId]
    if ($null -eq $node) {
        Write-Warning "Skipping volume ${volumeId}: no storage node found."
        $backupFail.Add($volumeId)
        Send-InfluxDbData -VolumeId $volumeId -Status 3
        continue
    }
    if (-not $queues.ContainsKey($node)) {
        $queues[$node] = [System.Collections.Generic.Stack[int]]::new()
    }
    $queues[$node].Push($volumeId)
    $jobRemaining++
}
Write-Host $(GetUtcDate), "Queued $jobRemaining backup jobs across $($queues.Count) storage nodes."

while ($jobRemaining -gt 0 -or $pending.Count -gt 0) {
    foreach ($handle in @($pending.Keys)) {
        $job = $pending[$handle]
        try {
            $result = Invoke-SFApi -Method GetAsyncResult -Params @{ asyncHandle = $handle; keepResult = $true } -ErrorAction Stop
        }
        catch {
            throw "Cannot check backup for volume $($job.VolumeId), handle ${handle}: $($_.Exception.Message)"
        }
        if ($result.Status -eq 'running') { continue }
        if ($result.Status -ne 'complete') {
            throw "Unexpected backup status '$($result.Status)' for volume $($job.VolumeId), handle $handle."
        }
        $pending.Remove($handle)
        if ($null -eq $result.Error -and $null -ne $result.Result) {
            $backupSuccess.Add($job.VolumeId)
            Send-InfluxDbData -VolumeId $job.VolumeId -Status 2
        }
        else {
            Write-Warning "Backup did not succeed for volume $($job.VolumeId), handle ${handle}: $($result.Error.Message)"
            $backupFail.Add($job.VolumeId)
            Send-InfluxDbData -VolumeId $job.VolumeId -Status 3
        }
    }

    if ($jobRemaining -gt 0) {
        $currentJob = GetCurrentJob -Mapping $vid2nid -Pending $pending
        foreach ($node in ($queues.Keys | Sort-Object)) {
            if ($queues[$node].Count -eq 0 -or $currentJob[$node] -ge $parallel) { continue }

            $volumeId = $queues[$node].Pop()
            $jobRemaining--
            $submitting = $false
            try {
                $volume = Get-SFVolume -VolumeId $volumeId -ErrorAction Stop
                $prefix = "$($sfClusterInfo.Name)-$($sfClusterInfo.UniqueID)/$($volume.Name)-$volumeId"
                $params = @{
                    volumeID = $volumeId
                    format = 'native'
                    script = 'bv_internal.py'
                    scriptParameters = @{
                        write = @{
                            awsAccessKeyID = $s3AccessKey
                            awsSecretAccessKey = $s3SecretKey
                            bucket = $s3Bucket
                            prefix = $prefix
                            endpoint = 's3'
                            hostname = $s3Endpoint
                        }
                    }
                }
                if ($useLastSnap) {
                    $snapshot = Get-SFSnapshot -VolumeID $volumeId -ErrorAction Stop |
                        Where-Object { $_.Name -eq $snapString } |
                        Sort-Object -Descending -Property CreateTime | Select-Object -First 1
                    if ($null -ne $snapshot) {
                        $params.snapshotID = [int]$snapshot.SnapshotID
                    }
                }
                if ($QoSBackupPolicyId -and $volume.QosPolicyID) {
                    $null = Set-SFQoSException -VolumeID $volumeId -QoSPolicyID $QoSBackupPolicyId
                }
                $submitting = $true
                $asyncJob = Invoke-SFApi -Method StartBulkVolumeRead -Params $params -ErrorAction Stop
                if ($null -eq $asyncJob.AsyncHandle) { throw "SolidFire returned no job handle." }
            }
            catch {
                if ($submitting) {
                    # An interrupted response can hide an accepted job.
                    Write-Warning "Could not confirm backup submission for volume $volumeId. Check SolidFire before retrying."
                }
                else {
                    Write-Warning "Could not prepare backup for volume ${volumeId}: $($_.Exception.Message)"
                }
                $backupFail.Add($volumeId)
                Send-InfluxDbData -VolumeId $volumeId -Status 3
                continue
            }
            $pending.Add($asyncJob.AsyncHandle, @{ VolumeId = $volumeId; Node = $node; Key = $asyncJob.Key })
            Write-Host $(GetUtcDate), "Submitted backup for volume $volumeId with handle $($asyncJob.AsyncHandle)."
            Send-InfluxDbData -VolumeId $volumeId -Status 1
        }
    }

    if ($jobRemaining -gt 0 -or $pending.Count -gt 0) { Start-Sleep -Seconds 2 }
}

Write-Host $(GetUtcDate), "Successful backups ($($backupSuccess.Count)): $($backupSuccess -join ', ')"
if ($backupFail.Count -gt 0) {
    throw "Backups failed or could not be confirmed for volumes: $($backupFail -join ', ')"
}
