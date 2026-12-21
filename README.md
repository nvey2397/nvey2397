# Nella Vey

**Role:** Principal Algorithm Architect

This private repository is the workspace for Nella Vey's work. Keep credentials, private keys, and recovery data out of the repository.

The GitHub repository is [`nvey2397/nella-vey`](https://github.com/nvey2397/nella-vey). Local commits are configured for OpenPGP signing with Nella's GPG key; a local pre-commit hook preloads the passphrase from the restricted coworker secrets file. The hook was verified after stopping `gpg-agent` with pinentry disabled; a full Windows restart has not been tested. SSH authentication must be unlocked locally before pushing.

GitHub recognizes the key's assigned no-reply address after enabling the private-email setting. The initial OpenPGP-signed commit has been pushed and displays GitHub's **Verified** badge.

## Recreate local authentication

Run [`setup-nella-auth.ps1`](./setup-nella-auth.ps1) from this repository once after restoring the Windows account and its local SSH/GPG key stores. The script requires elevation only to enable and start the Windows OpenSSH Agent. It reads credentials only from `C:\Users\Doc\_grynibor-secrets\gmail-coworkers-secrets.json`, restores the `github-nella` SSH host block and Nella's Git signing settings, installs the local pre-commit hook, preloads the SSH private key and GPG signing key, and verifies both key types.

The script refuses to replace an SSH block containing an unexpected alias or to continue without matching local key files and fingerprints. Private key material and passphrases are not copied into this repository.
