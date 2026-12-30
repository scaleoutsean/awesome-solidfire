# SolidFire `ListAccounts` in Blood

This is the Blood counterpart to the [Rust example](../solidfire-rust/rust-solidfire_jsonrpc_list_accounts/). It reads `Config.toml`, sends a JSON-RPC `ListAccounts` request using HTTP Basic authentication, and prints each account's name, ID, status, and volume IDs.

Install [Blood 0.0.23](https://github.com/anomalyco/blood/releases/tag/v0.0.23), Clang 16+, Git, and curl 8.4 or newer. From this directory:

```sh
cp Config.example.toml Config.toml
# Edit Config.toml with the cluster management URL, username, and password.
blood pkg fetch
blood build -o ./solidfire_list_accounts
./solidfire_list_accounts
```

The sample URL targets Element API 12.5. Keep `Config.toml` private; Git ignores it. curl verifies TLS and does not follow redirects. For a self-signed cluster certificate or a private CA, set `ca_cert` to the trusted PEM file and use a hostname or IP that matches the certificate.

```text
Account: demo (ID: 1)
  Status: active
  Volumes: Some([10, 11])
```

Run the offline tests with `blood test` after fetching the TOML dependency.

`curl` is used because Blood's TLS cryptography hasn't been audited. External modules such as `tls` cannot be used (`tls` does not support TLSv1.2 which is the highest version I can get on Solidfire Demo VM 12.5) unless you place a [reverse API proxy](https://github.com/scaleoutsean/pqss-postquantum-solidfire-santricty) in front of the SolidFire MVIP.
