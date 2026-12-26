# SolidFire skills

- [SolidFire Element API](solidfire-element-api/SKILL.md): Find Element API methods, check version compatibility, and draft JSON-RPC requests.
- Go: [solidFire-go](https://github.com/scaleoutsean/solidfire-go) supports API 12.5 and includes a PQC proxy example and a SolidFire CSI driver with end-to-end examples in Go. [Terraform Provider SolidFire](https://github.com/scaleoutsean/terraform-provider-solidfire) uses the same SDK and contains various end-to-end examples.
- Perl example: [perl-utils.pl](/scripts/perl-utils.pl) shows how to consume SolidFire API from Perl. A more comprehensive Perl example (storage plugin for Proxmox 9.3) can be found [here](https://github.com/scaleoutsean/firemox/tree/master/solidfire-proxmox).
- PowerShell: [SolidFire feedback provider](./solidfire-powershell/) suggests corrections for volume cmdlets. [scripts/parallel-backup-to-s3-v3.ps1](/scripts/scripts/parallel-backup-to-s3-v3.ps1) demonstrates the use of built-in backup to S3 from PowerShell. [Firemox](https://github.com/scaleoutsean/firemox) contains a full-featured PowerShell TUI with a storage plugin for SolidFire (in Powershell).
- Python: [sfc](https://github.com/scaleoutsean/sfc/tree/master/sfc) demonstrates the use of the requests-based access without SolidFire Python SDK in a performance-monitoring application.
- Ansible: the main resource is [netapp.solidfire](https://github.com/scaleoutsean/netapp.solidfire/) which revived the abandoned NetApp SolidFire Ansible collection. [SolidBackup](https://github.com/scaleoutsean/solidbackup) demonstrates the use of PowerShell to drive Ansible
- .NET: [SolidFire WAC Gateway](https://github.com/scaleoutsean/solidfire-wac-gateway-client) and [SolidFire WAC Extension](https://github.com/scaleoutsean/solidfire-wac-extension).
- TypeScript and JavaScript: see [SolidFire MCP Server](https://github.com/scaleoutsean/solidfire-mcp-server).
- Rust: an example may be found [here](./solidfire-rust/).
- Blood: The [ListAccounts example](./solidfire-blood/) uses curl for HTTPS while Blood's TLS is in pre-alpha.
