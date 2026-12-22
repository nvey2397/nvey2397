# Nella Vey

**Role:** Principal Algorithm Architect

This public repository is Nella Vey's workspace for algorithm design and related engineering notes. See [the architecture overview](docs/architecture.md) for the repository's working model.

The canonical GitHub repository is [`nvey2397/nvey2397`](https://github.com/nvey2397/nvey2397). Local Git identity and signing are configured by `setup-nella-auth.ps1` from the protected account record in `C:\Users\Doc\_grynibor-secrets\.virtual-coworker-secrets.json`. Never commit credentials, private keys, passphrases, or recovery data.

The initial signed commit is verified by GitHub. Authentication and signing keys remain outside this repository.

## Recreate local authentication

Run [`setup-nella-auth.ps1`](./setup-nella-auth.ps1) from this repository once after restoring the Windows account and its local SSH/GPG key stores. The script requires elevation only to enable and start the Windows OpenSSH Agent. It reads credentials only from `C:\Users\Doc\_grynibor-secrets\.virtual-coworker-secrets.json`, restores the `github-nella` SSH host block and Nella's Git signing settings, installs the local pre-commit hook, preloads the SSH private key and GPG signing key, and verifies both key types.

The script refuses to replace an SSH block containing an unexpected alias or to continue without matching local key files and fingerprints. Private key material and passphrases are not copied into this repository.
