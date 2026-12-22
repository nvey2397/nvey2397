[CmdletBinding()]
param(
    [ValidateSet('Setup', 'PreCommit')]
    [string]$Mode = 'Setup'
)

$ErrorActionPreference = 'Stop'
$script:RepoRoot = $PSScriptRoot
$script:SecretsPath = Join-Path $env:USERPROFILE '_grynibor-secrets\.virtual-coworker-secrets.json'
$script:RecordName = 'virtual-coworker-01'
$script:ExpectedCharacter = 'Nella Vey'
$script:ExpectedGithubAccount = 'nvey2397'
$script:ExpectedOrigin = 'git@github-nella:nvey2397/nvey2397.git'
$script:GitExe = (Get-Command git.exe -ErrorAction Stop).Source
$script:GitRoot = Split-Path (Split-Path $script:GitExe)
$gpgCandidates = @(
    'C:\Program Files\Git\usr\bin\gpg.exe',
    (Join-Path $script:GitRoot 'usr\bin\gpg.exe')
)
$script:GpgExe = $gpgCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
$script:GpgConf = 'C:\Program Files\Git\usr\bin\gpgconf.exe'
$script:GpgPreset = 'C:\Program Files\Git\usr\lib\gnupg\gpg-preset-passphrase.exe'
$script:SshExe = (Get-Command ssh.exe -ErrorAction Stop).Source
$script:SshKeygen = (Get-Command ssh-keygen.exe -ErrorAction Stop).Source
$script:AgentConfigPath = Join-Path $env:USERPROFILE '.gnupg\gpg-agent.conf'
$script:SshConfigPath = Join-Path $env:USERPROFILE '.ssh\config'

function Get-NellaAccount {
    if (-not (Test-Path -LiteralPath $script:SecretsPath -PathType Leaf)) {
        throw "Restricted local secrets file is missing: $script:SecretsPath"
    }

    $data = Get-Content -LiteralPath $script:SecretsPath -Raw | ConvertFrom-Json
    $recordProperty = $data.accounts.PSObject.Properties[$script:RecordName]
    if ($null -eq $recordProperty) {
        throw "Nella's account record '$script:RecordName' was not found."
    }

    $account = $recordProperty.Value
    if ($account.identity.display_name -ne $script:ExpectedCharacter) {
        throw 'The expected Nella Vey account record was not found.'
    }
    if ($account.github.ssh_authentication_key.github_account -ne $script:ExpectedGithubAccount) {
        throw 'The SSH key metadata is not associated with Nella Vey''s expected GitHub account.'
    }
    if ($account.github.gpg_signing_key.fingerprint -notmatch '^[A-F0-9]{40}$') {
        throw 'The GPG signing-key fingerprint is missing or malformed.'
    }

    return $account
}

function Get-GpgKeygrip {
    param([Parameter(Mandatory)][string]$Fingerprint)

    $rows = @(& $script:GpgExe --batch --with-colons --with-keygrip --list-secret-keys $Fingerprint 2>$null)
    if ($LASTEXITCODE -ne 0) {
        throw "GPG could not find the expected secret key $Fingerprint."
    }

    for ($index = 0; $index -lt $rows.Count - 1; $index++) {
        $fields = $rows[$index] -split ':'
        if ($fields.Count -gt 9 -and $fields[0] -eq 'fpr' -and $fields[9] -eq $Fingerprint) {
            $nextFields = $rows[$index + 1] -split ':'
            if ($nextFields.Count -gt 9 -and $nextFields[0] -eq 'grp' -and $nextFields[9] -match '^[A-F0-9]{40}$') {
                return $nextFields[9]
            }
        }
    }

    throw "GPG did not return a keygrip for $Fingerprint."
}

function Invoke-GpgPreset {
    param([Parameter(Mandatory)]$Account)

    $key = $Account.github.gpg_signing_key
    $passphrase = [string]$key.passphrase
    if ([string]::IsNullOrEmpty($passphrase)) {
        throw 'Nella''s GPG passphrase is missing from the restricted local secrets file.'
    }

    $keygrip = Get-GpgKeygrip -Fingerprint $key.fingerprint
    $null = & $script:GpgConf --launch gpg-agent 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not launch gpg-agent.'
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $script:GpgPreset
    $startInfo.Arguments = "--preset $keygrip"
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $gitBin = 'C:\Program Files\Git\usr\bin'
    $startInfo.WorkingDirectory = $gitBin
    $startInfo.EnvironmentVariables['PATH'] = "$gitBin;$($env:PATH)"

    $process = New-Object System.Diagnostics.Process
    $passphraseBytes = $null
    try {
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw 'Could not start gpg-preset-passphrase.'
        }

        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $passphraseBytes = [System.Text.UTF8Encoding]::new($false).GetBytes($passphrase)
        $process.StandardInput.BaseStream.Write($passphraseBytes, 0, $passphraseBytes.Length)
        $process.StandardInput.BaseStream.WriteByte(10)
        $process.StandardInput.BaseStream.Flush()
        $process.StandardInput.Close()
        $process.WaitForExit()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $null = $stdoutTask.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) {
            throw "gpg-preset-passphrase failed with exit code $($process.ExitCode)."
        }
        if (-not [string]::IsNullOrWhiteSpace($stderr)) {
            [Console]::Error.WriteLine($stderr.Trim())
        }
    } finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
        if ($null -ne $passphraseBytes) {
            [Array]::Clear($passphraseBytes, 0, $passphraseBytes.Length)
        }
        $passphrase = $null
        $passphraseBytes = $null
        $startInfo = $null
    }
}

function Save-TextFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Lines
    )

    $content = [string]::Join([Environment]::NewLine, $Lines)
    if ($Lines.Count -gt 0) {
        $content += [Environment]::NewLine
    }

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        if ([IO.File]::ReadAllText($Path) -ceq $content) {
            return
        }
        $backupPath = "$Path.bak-$(Get-Date -Format 'yyyyMMddHHmmssfff')"
        Copy-Item -LiteralPath $Path -Destination $backupPath
        Write-Output "Preserved prior configuration at $backupPath"
    } else {
        $parent = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
            $null = New-Item -ItemType Directory -Path $parent
        }
    }

    [IO.File]::WriteAllText($Path, $content, [System.Text.UTF8Encoding]::new($false))
}

function Set-SshHostBlock {
    param([Parameter(Mandatory)][string]$IdentityFile)

    $identityForConfig = $IdentityFile.Replace('\', '/')
    $block = "Host github-nella{0}    HostName github.com{0}    User git{0}    IdentityFile `"$identityForConfig`"{0}    IdentitiesOnly yes{0}    AddKeysToAgent yes" -f [Environment]::NewLine

    if (Test-Path -LiteralPath $script:SshConfigPath -PathType Leaf) {
        $content = [IO.File]::ReadAllText($script:SshConfigPath)
        $pattern = '(?ms)^[ \t]*Host[ \t]+github-nella[ \t]*\r?$.*?(?=^[ \t]*(?:Host|Match)[ \t]+|\z)'
        $matches = [regex]::Matches($content, $pattern)
        if ($matches.Count -gt 1) {
            throw 'Multiple github-nella SSH host blocks exist; refusing to overwrite them.'
        }
        if ($matches.Count -eq 1) {
            $oldBlock = $matches[0].Value
            $replacement = $block + [Environment]::NewLine
            $content = $content.Remove($matches[0].Index, $matches[0].Length).Insert($matches[0].Index, $replacement)
        } else {
            if ($content.Length -gt 0 -and -not $content.EndsWith([Environment]::NewLine)) {
                $content += [Environment]::NewLine
            }
            if ($content.Length -gt 0) {
                $content += [Environment]::NewLine
            }
            $content += $block
        }
        Save-TextFile -Path $script:SshConfigPath -Lines @($content -split "`r?`n")
    } else {
        Save-TextFile -Path $script:SshConfigPath -Lines @($block -split "`r?`n")
    }
}

function Set-AgentConfig {
    $lines = if (Test-Path -LiteralPath $script:AgentConfigPath -PathType Leaf) {
        [IO.File]::ReadAllLines($script:AgentConfigPath)
    } else {
        @()
    }

    if ($lines -match '^\s*allow-preset-passphrase\s*(#.*)?$') {
        return
    }

    $updated = @($lines)
    if ($updated.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($updated[-1])) {
        $updated += ''
    }
    $updated += 'allow-preset-passphrase'
    Save-TextFile -Path $script:AgentConfigPath -Lines $updated
}

function Install-PreCommitHook {
    $hooksPath = (& $script:GitExe -C $script:RepoRoot rev-parse --git-path hooks).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not locate this repository''s Git hooks directory.'
    }
    if (-not [IO.Path]::IsPathRooted($hooksPath)) {
        $hooksPath = Join-Path $script:RepoRoot $hooksPath
    }
    if (-not (Test-Path -LiteralPath $hooksPath -PathType Container)) {
        $null = New-Item -ItemType Directory -Path $hooksPath
    }

    $hookPath = Join-Path $hooksPath 'pre-commit'
    $hook = @'
#!/bin/sh
# Managed by setup-nella-auth.ps1
repo_root=$(git rev-parse --show-toplevel) || exit 1
script_path=$(cygpath -w "$repo_root/setup-nella-auth.ps1") || exit 1
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$script_path" -Mode PreCommit
result=$?
if [ "$result" -ne 0 ]; then
    echo "Nella's GPG passphrase could not be preloaded; commit signing aborted." >&2
    exit "$result"
fi
exit 0
'@
    $hookLines = $hook -split "`r?`n"

    if (Test-Path -LiteralPath $hookPath -PathType Leaf) {
        $existing = [IO.File]::ReadAllText($hookPath)
        if ($existing -notmatch 'Managed by setup-nella-auth\.ps1' -and $existing -notmatch 'pre-commit\.ps1') {
            throw "An unmanaged pre-commit hook already exists at $hookPath; refusing to replace it."
        }
    }

    Save-TextFile -Path $hookPath -Lines $hookLines
}

function Set-RepositoryConfig {
    $top = (& $script:GitExe -C $script:RepoRoot rev-parse --show-toplevel).Trim()
    if ($LASTEXITCODE -ne 0 -or [IO.Path]::GetFullPath($top) -ne [IO.Path]::GetFullPath($script:RepoRoot)) {
        throw 'Run this script from the Nella Vey repository where it is stored.'
    }

    $originOutput = & $script:GitExe -C $script:RepoRoot remote get-url origin 2>$null
    $originExit = $LASTEXITCODE
    if ($originExit -eq 0) {
        $origin = ($originOutput -join '').Trim()
        $acceptedOrigins = @(
            $script:ExpectedOrigin,
            'git@github-nella:nvey2397/nella-vey.git',
            'git@github.com:nvey2397/nella-vey.git',
            'https://github.com/nvey2397/nella-vey.git',
            'https://github.com/nvey2397/nvey2397.git'
        )
        if ($origin -notin $acceptedOrigins) {
            throw "Unexpected origin URL '$origin'; refusing to replace it."
        }
        if ($origin -ne $script:ExpectedOrigin) {
            & $script:GitExe -C $script:RepoRoot remote set-url origin $script:ExpectedOrigin
            if ($LASTEXITCODE -ne 0) {
                throw 'Could not set the Nella Vey origin URL.'
            }
        }
    } elseif ($originExit -eq 2) {
        & $script:GitExe -C $script:RepoRoot remote add origin $script:ExpectedOrigin
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not add the Nella Vey origin URL.'
        }
    } else {
        throw 'Could not inspect the origin remote.'
    }

    $gpg = (Get-Command $script:GpgExe).Source
    $key = $script:Account.github.gpg_signing_key
    $settings = @(
        @('user.name', $script:ExpectedCharacter),
        @('user.email', [string]$key.user_id),
        @('commit.gpgsign', 'true'),
        @('gpg.format', 'openpgp'),
        @('gpg.program', $gpg),
        @('user.signingkey', [string]$key.fingerprint)
    )
    foreach ($setting in $settings) {
        & $script:GitExe -C $script:RepoRoot config --local $setting[0] $setting[1]
        if ($LASTEXITCODE -ne 0) {
            throw "Could not set the local Git option $($setting[0])."
        }
    }
}

function Test-SshConfiguration {
    param(
        [Parameter(Mandatory)][string]$PrivateKeyPath,
        [Parameter(Mandatory)][string]$PublicKeyPath,
        [Parameter(Mandatory)][string]$ExpectedFingerprint
    )

    foreach ($path in @($PrivateKeyPath, $PublicKeyPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Required local SSH key file is missing: $path"
        }
    }

    $keyOutput = @(& $script:SshKeygen -lf $PublicKeyPath -E sha256 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not read the local SSH public-key fingerprint.'
    }
    $fingerprintMatch = [regex]::Match(($keyOutput -join ' '), 'SHA256:[A-Za-z0-9+/=]+')
    if (-not $fingerprintMatch.Success -or $fingerprintMatch.Value -ne $ExpectedFingerprint) {
        throw 'The local SSH public key does not match the recorded Nella Vey fingerprint.'
    }

    $sshOutput = @(& $script:SshExe -G github-nella 2>$null)
    if ($LASTEXITCODE -ne 0) {
        throw 'OpenSSH could not resolve the github-nella host alias.'
    }
    $hostnameLine = $sshOutput | Where-Object { $_ -match '^hostname\s+' } | Select-Object -First 1
    $userLine = $sshOutput | Where-Object { $_ -match '^user\s+' } | Select-Object -First 1
    $hostname = if ($null -ne $hostnameLine) { $hostnameLine -replace '^hostname\s+', '' } else { '' }
    $user = if ($null -ne $userLine) { $userLine -replace '^user\s+', '' } else { '' }
    $identityFiles = @($sshOutput | Where-Object { $_ -match '^identityfile\s+' } | ForEach-Object { ($_ -replace '^identityfile\s+', '').Replace('\', '/') })
    $expectedIdentity = $PrivateKeyPath.Replace('\', '/')
    if ($hostname -ne 'github.com' -or $user -ne 'git' -or $identityFiles -notcontains $expectedIdentity) {
        throw 'The resolved github-nella SSH settings do not match the expected host, user, and key.'
    }
}

function Add-SshKeyPromptFree {
    param(
        [Parameter(Mandatory)][string]$PrivateKeyPath,
        [Parameter(Mandatory)][string]$ExpectedFingerprint
    )

    $sshAgent = Get-Command ssh-agent.exe -ErrorAction SilentlyContinue
    $sshAdd = Get-Command ssh-add.exe -ErrorAction SilentlyContinue
    if ($null -eq $sshAgent -or $null -eq $sshAdd) {
        throw 'OpenSSH agent and ssh-add were not found.'
    }

    $identities = @(& $sshAdd.Source -l -E sha256 2>&1)
    $identityStatus = $LASTEXITCODE
    if ($identityStatus -eq 0 -and ($identities -join ' ') -match [regex]::Escape($ExpectedFingerprint)) {
        return
    }
    if ($identityStatus -notin @(0, 1)) {
        throw 'Could not inspect the Windows OpenSSH Agent identities.'
    }

    $askpassId = [Guid]::NewGuid().ToString('N')
    $askpassPath = Join-Path $env:TEMP ('nella-ssh-askpass-' + $askpassId + '.cmd')
    $askpassScriptPath = Join-Path $env:TEMP ('nella-ssh-askpass-' + $askpassId + '.ps1')
    $askpass = @'
$ErrorActionPreference = 'Stop'
$secretsPath = Join-Path $env:USERPROFILE '_grynibor-secrets\.virtual-coworker-secrets.json'
$data = Get-Content -LiteralPath $secretsPath -Raw | ConvertFrom-Json
[Console]::Out.Write($data.accounts.'virtual-coworker-01'.github.ssh_authentication_key.passphrase)
'@
    $passphraseBytes = $null
    try {
        [IO.File]::WriteAllText($askpassScriptPath, $askpass, [System.Text.UTF8Encoding]::new($false))
        $askpassWrapper = "@echo off`r`npowershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$askpassScriptPath`"`r`n"
        [IO.File]::WriteAllText($askpassPath, $askpassWrapper, [System.Text.UTF8Encoding]::new($false))

        $agentService = Get-Service -Name ssh-agent -ErrorAction SilentlyContinue
        if ($null -ne $agentService) {
            $agentStartup = Get-CimInstance Win32_Service -Filter "Name='ssh-agent'" | Select-Object -ExpandProperty StartMode
            if ($agentStartup -ne 'Auto') {
                try {
                    Set-Service -Name ssh-agent -StartupType Automatic -ErrorAction Stop
                } catch {
                    throw 'The Windows OpenSSH Agent startup mode could not be configured. It may require elevation.'
                }
            }
            if ($agentService.Status -ne 'Running') {
                try {
                    Start-Service -Name ssh-agent -ErrorAction Stop
                } catch {
                    throw 'The Windows OpenSSH Agent service could not be started. It may require elevation.'
                }
            }
        } else {
            $null = & $sshAgent.Source -s 2>&1
        }

        $oldAskpass = $env:SSH_ASKPASS
        $oldAskpassRequire = $env:SSH_ASKPASS_REQUIRE
        $oldDisplay = $env:DISPLAY
        $env:SSH_ASKPASS = $askpassPath
        $env:SSH_ASKPASS_REQUIRE = 'force'
        $env:DISPLAY = 'nella-local'
        try {
            $output = @(& $sshAdd.Source $PrivateKeyPath 2>&1)
            if ($LASTEXITCODE -ne 0) {
                throw 'ssh-add could not preload the Nella Vey private key.'
            }
        } finally {
            $env:SSH_ASKPASS = $oldAskpass
            $env:SSH_ASKPASS_REQUIRE = $oldAskpassRequire
            $env:DISPLAY = $oldDisplay
        }
    } finally {
        if (Test-Path -LiteralPath $askpassPath) {
            Remove-Item -LiteralPath $askpassPath -Force
        }
        if (Test-Path -LiteralPath $askpassScriptPath) {
            Remove-Item -LiteralPath $askpassScriptPath -Force
        }
        $passphraseBytes = $null
    }
}

function Test-GpgSigning {
    param([Parameter(Mandatory)][string]$Fingerprint)

    $testDirectory = Join-Path $env:TEMP ('nella-gpg-probe-' + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $testDirectory
    $dataPath = Join-Path $testDirectory 'probe.txt'
    $signaturePath = Join-Path $testDirectory 'probe.txt.asc'
    try {
        [IO.File]::WriteAllText($dataPath, 'Nella Vey prompt-free signing probe.', [Text.Encoding]::ASCII)
        $null = & $script:GpgExe --batch --pinentry-mode error --local-user $Fingerprint --detach-sign --output $signaturePath $dataPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw 'GPG could not sign the local probe without pinentry.'
        }
        $null = & $script:GpgExe --batch --verify $signaturePath $dataPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw 'The local GPG signing probe did not verify.'
        }
    } finally {
        if (Test-Path -LiteralPath $testDirectory) {
            Remove-Item -LiteralPath $testDirectory -Recurse -Force
        }
    }
}

foreach ($requiredPath in @($script:GpgExe, $script:GpgConf, $script:GpgPreset)) {
    if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
        throw "Required GPG utility is missing: $requiredPath"
    }
}

$script:Account = Get-NellaAccount
$script:GpgHome = [string]$script:Account.github.gpg_signing_key.keyring_path
if (-not (Test-Path -LiteralPath $script:GpgHome -PathType Container)) {
    throw "The recorded GPG keyring directory is missing: $script:GpgHome"
}
if ($Mode -eq 'PreCommit') {
    Invoke-GpgPreset -Account $script:Account
    return
}

$sshMetadata = $script:Account.github.ssh_authentication_key
$sshPrivatePath = [string]$sshMetadata.private_key_file
$sshPublicPath = [string]$sshMetadata.public_key_file
if (-not (Test-Path -LiteralPath $sshPrivatePath -PathType Leaf)) {
    $candidate = Join-Path $env:USERPROFILE '.ssh\id_ed25519_nella_vey_github'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        $sshPrivatePath = $candidate
        $sshPublicPath = "$candidate.pub"
    }
}

if (-not (Test-Path -LiteralPath $script:GpgExe -PathType Leaf)) {
    throw "GPG executable is missing: $script:GpgExe"
}
Set-SshHostBlock -IdentityFile $sshPrivatePath
Test-SshConfiguration -PrivateKeyPath $sshPrivatePath -PublicKeyPath $sshPublicPath -ExpectedFingerprint ([string]$sshMetadata.fingerprint)
Set-AgentConfig
Set-RepositoryConfig
Install-PreCommitHook
Add-SshKeyPromptFree -PrivateKeyPath $sshPrivatePath -ExpectedFingerprint ([string]$sshMetadata.fingerprint)
Invoke-GpgPreset -Account $script:Account
Test-GpgSigning -Fingerprint ([string]$script:Account.github.gpg_signing_key.fingerprint)
Write-Output 'Nella Vey local Git, SSH, and prompt-free GPG signing settings are configured and verified.'
