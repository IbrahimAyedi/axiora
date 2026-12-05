# Pure preflight helpers; dot-sourcing this file never starts or connects to PostgreSQL.
Set-StrictMode -Version Latest
function Assert-PhysicalPath {
    param([Parameter(Mandatory=$true)][string]$Path,
          [Parameter(Mandatory=$true)][string]$AuthorizedPath)
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.StartsWith('\\') -or $Path.Contains('::')) {
        throw 'Only an absolute local filesystem path is allowed.'
    }
    $canonical = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $authorized = [System.IO.Path]::GetFullPath($AuthorizedPath).TrimEnd('\')
    if (-not [string]::Equals($canonical, $authorized, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'Path differs from the fixed authorized location.'
    }
    # Resolve-Path alone does not resolve NTFS junctions. Reject reparse points
    # on every existing component, including workspace ancestors and files.
    $component = Get-Item -LiteralPath $canonical -Force -ErrorAction Stop
    while ($null -ne $component) {
        if (($component.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Redirected filesystem component is forbidden.'
        }
        if ($component -is [System.IO.FileInfo]) { $component = $component.Directory }
        else { $component = $component.Parent }
    }
    return $canonical
}
function Assert-SystemIdentifier {
    param([string]$Physical, [string]$Expected)
    if ($Physical -cnotmatch '^[0-9]{10,20}$' -or $Expected -cnotmatch '^[0-9]{10,20}$' -or $Physical -cne $Expected) {
        throw 'Physical system identifier mismatch.'
    }
}

function Assert-SqlIdentity {
    param([string[]]$Fields, $Manifest, $Target, [string]$ClusterPath)
    if ($Fields.Count -ne 9) { throw 'Unexpected SQL identity format.' }
    if ($Fields[0] -cne $Target.database -or $Fields[1] -cne 'axiora_it_operator' -or
        $Fields[2] -cne $Target.host -or $Fields[3] -cne [string]$Target.port -or
        $Fields[4] -notmatch '^17[0-9]{4}$' -or $Fields[5] -cne 'origin' -or
        $Fields[7] -cne [string]$Manifest.systemIdentifier -or $Fields[8] -cne [string]$Manifest.marker) {
        throw 'SQL identity mismatch.'
    }
    $null = Assert-PhysicalPath $Fields[6] $ClusterPath
    Assert-SystemIdentifier $Fields[7] $Manifest.systemIdentifier
}

function Assert-ClusterTree {
    param([string]$Path)
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    while ($pending.Count -gt 0) {
        foreach ($entry in (Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction Stop)) {
            if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw 'Redirected cluster entry is forbidden.'
            }
            # Never descend into a junction before examining its attributes.
            if ($entry.PSIsContainer) { $pending.Push($entry.FullName) }
        }
    }
}
