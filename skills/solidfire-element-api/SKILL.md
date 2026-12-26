---
name: solidfire-element-api
description: Find NetApp SolidFire Element API methods, check version compatibility, and draft JSON-RPC requests for cluster and storage operations.
---

# SolidFire Element API

## Workflow

1. Identify the operation, whether it reads or changes cluster state, and the target Element version. If the version is unknown, label compatibility as unverified.
2. Use an HTTP SolidFire MCP server (https://solidfire.mcp.scaleoutsean.com), if available, to search for candidate methods and look up the exact method and request examples. Alternatively, install local copy from [the repo](https://github.com/scaleoutsean/solidfire-mcp-server) (stdio or HTTP). Its catalog covers Element OS 12.7. Use the Element API documentation for the target version to confirm method availability and parameters, or as a fallback if the server is unavailable ([SolidFire API documentation for latest release](https://docs.netapp.com/us-en/element-software/api/concept_element_api_about_the_api.html)).
3. The API is versioned and earliest deployed versions in 2027 are patch versions above 12.0. Use `GetClusterVersionInfo` on the SolidFire Management Virtual IP (MVIP) and JSON-RPC endpoint for version 12.3 to find cluster API version (e.g. 12.5, found in the response of the command `curl -s --request POST --url https://${MVIP}/json-rpc/12.3 --data '{"method": "GetClusterVersionInfo", "params": {},"id": 1}'`), change to the discovered version endpoint and run `GetAPI` (SolidFire MCP: `get_api` tool) to find all available API actions for that version: `curl -s --request POST --url https://${MVIP}/json-rpc/12.5 --data '{"method": "GetAPI", "params": {},"id": 1}'`. GetAPI does not claim all methods work on earlier versions - it only returns the methods available for the current version as well as the list of all RPC endpoints for earlier versions. If you want to see if a method is available in version 11.0, change to the 11.0 endpoint and run `GetAPI` there. Note that in-upgrade clusters may have a different version in `proposedVersion` (current version remains available after upgrade, only temporarily not latest; endpoints continue to work).
4. Draft a JSON-RPC request with placeholders for environment-specific values. Check that the request is valid JSON; catalog examples may contain placeholders that are not valid JSON as written.
5. Explain the expected result or state change. Treat example requests as drafts; do not send a state-changing request without explicit authorization for the target and operation.
6. Postman JSON file for SolidFire 12.7 may be found [here](./SolidFire-Element12.7-PostmanCollection-20221212.json)

## Basic Examples

- `GetClusterVersionInfo` request and response:

```json
{
	"method": "GetClusterVersionInfo",
    "params": {},
    "id": 1
}
```

```json 
{"id":1,"result":{"clusterAPIVersion":"12.5","clusterVersion":"12.5.0.897","clusterVersionInfo":[{"nodeID":1,"nodeInternalRevision":"BuildType=Release Element=magnesium Release=magnesium-patch5-rel ReleaseShort=magnesium-patch5-rel Version=12.5.0.1310 Repository=magnesium-patch5-rel VCS=git Revision=c53bcd206ed5 Options=timing,trace BuildDate=2022-04-29T01:35:01UTC md5=e2e1be4036b72b27c67ad04ad61eaf04","nodeVersion":"12.5.0.897"}],"softwareVersionInfo":{"currentVersion":"12.5.0.897","nodeID":0,"packageName":"","pendingVersion":"12.5.0.897","startTime":""}}}
```

- `CreateVolume`: the minimum size is 1073741824 (1 GiB), volume name must contain at least three characters. Volumes are keyed on VolumeID while volume names may be duplicated.

```json
{  "method": "CreateVolume","params": {"name": "testvol01","accountID": 1,"totalSize": 1073741824,"enable512e": false,"access": "readWrite","attributes": {}, "qosPolicyID": "1","enableSnapMirrorReplication": false},"id": 2}
```

Response is the Volume object:

```json
{"id":2,"result":{"curve":{"1048576":15000,"131072":1950,"16384":270,"262144":3900,"32768":500,"4096":100,"524288":7600,"65536":1000,"8192":160},"volume":{"access":"readWrite","accountID":1,"attributes":{},"blockSize":4096,"createTime":"2026-12-25T19:06:05Z","currentProtectionScheme":"singleHelix","deleteTime":"","enable512e":false,"enableSnapMirrorReplication":false,"fifoSize":5,"iqn":"iqn.2010-01.com.solidfire:gjqn.testvol01.11","lastAccessTime":null,"lastAccessTimeIO":null,"minFifoSize":0,"name":"testvol01","previousProtectionScheme":null,"purgeTime":"","qos":{"burstIOPS":1500,"burstTime":60,"curve":{"1048576":15000,"131072":1950,"16384":270,"262144":3900,"32768":500,"4096":100,"524288":7600,"65536":1000,"8192":160},"maxIOPS":1300,"minIOPS":50},"qosPolicyID":1,"scsiEUIDeviceID":"676a716e0000000bf47acc0100000000","scsiNAADeviceID":"6f47acc100000000676a716e0000000b","sliceCount":0,"status":"active","totalSize":1073741824,"virtualVolumeID":null,"volumeAccessGroups":[],"volumeConsistencyGroupUUID":"5230e662-82c4-447f-bdf4-7026afe91052","volumeID":11,"volumePairs":[],"volumeUUID":"6ba68fa2-6d27-425b-8427-e1984fbdf7d2"},"volumeID":11}}
```

- `DeleteVolume` with the VolumeID of the volume to be deleted:

```json
{ "method": "DeleteVolume", "params": { "volumeID": 11 }, "id": 3 }
```

Response is a deleted Volume object:

```json
{"id":3,"result":{"volume":{"access":"readWrite","accountID":1,"attributes":{},"blockSize":4096,"createTime":"2026-12-25T19:06:05Z","currentProtectionScheme":"singleHelix","deleteTime":"2026-12-25T19:10:12Z","enable512e":false,"enableSnapMirrorReplication":false,"fifoSize":5,"iqn":"iqn.2010-01.com.solidfire:gjqn.testvol01.11","lastAccessTime":null,"lastAccessTimeIO":null,"minFifoSize":0,"name":"testvol01","previousProtectionScheme":null,"purgeTime":"2026-12-26T03:10:12Z","qos":{"burstIOPS":1500,"burstTime":60,"curve":{"1048576":15000,"131072":1950,"16384":270,"262144":3900,"32768":500,"4096":100,"524288":7600,"65536":1000,"8192":160},"maxIOPS":1300,"minIOPS":50},"qosPolicyID":1,"scsiEUIDeviceID":"676a716e0000000bf47acc0100000000","scsiNAADeviceID":"6f47acc100000000676a716e0000000b","sliceCount":1,"status":"deleted","totalSize":1073741824,"virtualVolumeID":null,"volumeAccessGroups":[],"volumeConsistencyGroupUUID":"5230e662-82c4-447f-bdf4-7026afe91052","volumeID":11,"volumePairs":[],"volumeUUID":"6ba68fa2-6d27-425b-8427-e1984fbdf7d2"}}}
```

- Deleted volumes expire after their purge time, as indicated by the `purgeTime` field in the Volume object, and may be purged earlire:

```json
{ "method": "PurgeDeletedVolume", "params": { "volumeID": 11 }, "id": 4 }
```

Successful purge returns an empty result object:

```json
{"id":4,"result":{}}
```