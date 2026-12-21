# Run as the same Windows user that starts the Oakai development server.
[CmdletBinding(SupportsShouldProcess)]
param(
    # Override only for an isolated test. The server always uses the default.
    [ValidateNotNullOrEmpty()]
    [string] $ConfigDirectory = (Join-Path $HOME '.config\oakai')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'This development server uses Windows DPAPI. Run this script on Windows.'
}

Add-Type -AssemblyName System.Security
$directory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ConfigDirectory)
$target = Join-Path $directory 'provider-key.dpapi'
$scope = [System.Security.Cryptography.DataProtectionScope]::CurrentUser

function Assert-OakaiProviderKey {
    param([string] $Path)

    $clear = $null
    try {
        $blob = [System.IO.File]::ReadAllBytes($Path)
        $clear = [System.Security.Cryptography.ProtectedData]::Unprotect($blob, $null, $scope)
        if ($clear.Length -ne 32) {
            throw 'Unexpected key length.'
        }
    } catch {
        throw 'Cannot verify the Oakai provider key. Check the original Windows account and computer. No existing key was replaced.'
    } finally {
        if ($null -ne $clear) {
            [Array]::Clear($clear, 0, $clear.Length)
        }
    }
}

if ([System.IO.File]::Exists($target)) {
    Assert-OakaiProviderKey -Path $target
    Write-Output 'The Oakai provider key is already usable. It was left unchanged.'
    return
}
if (-not $PSCmdlet.ShouldProcess($target, 'Create a Windows user-protected Oakai provider key')) {
    return
}

[void] [System.IO.Directory]::CreateDirectory($directory)
$random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$key = [byte[]]::new(32)
try {
    $random.GetBytes($key)
    $protected = [System.Security.Cryptography.ProtectedData]::Protect($key, $null, $scope)
} finally {
    [Array]::Clear($key, 0, $key.Length)
    $random.Dispose()
}

# Verify the protected file before publishing it. Move without overwrite also
# protects a key created by another process after the initial existence check.
$tempFile = Join-Path $directory ([System.IO.Path]::GetRandomFileName())
$stream = [System.IO.File]::Open($tempFile, [System.IO.FileMode]::CreateNew)
try {
    try {
        $stream.Write($protected, 0, $protected.Length)
        $stream.Flush($true)
    } finally {
        $stream.Dispose()
    }
    $owner = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = [System.Security.AccessControl.FileSecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new(
        $owner, 'FullControl', 'Allow'
    ))
    Set-Acl -LiteralPath $tempFile -AclObject $acl
    Assert-OakaiProviderKey -Path $tempFile
    [System.IO.File]::Move($tempFile, $target)
} finally {
    if ([System.IO.File]::Exists($tempFile)) {
        Remove-Item -LiteralPath $tempFile
    }
}
Write-Output 'Created and verified the Oakai provider key for this Windows user.'
