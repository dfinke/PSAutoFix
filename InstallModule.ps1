[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Position = 0)]
    [Alias('FullPath')]
    [string]$Destination = (Join-Path (($env:PSModulePath -split [IO.Path]::PathSeparator)[0]) 'PSAutoFix')
)

$ErrorActionPreference = 'Stop'
$module = Test-ModuleManifest -Path (Join-Path $PSScriptRoot 'PSAutoFix.psd1')
$files = @('PSAutoFix.psd1', 'PSAutoFix.psm1', 'auto-fix.md', 'README.md', 'CHANGELOG.md', 'LICENSE')
foreach ($file in $files) {
    if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) {
        throw "Required module file is missing: $file"
    }
}
if ($PSCmdlet.ShouldProcess($Destination, "Install PSAutoFix $($module.Version)")) {
    $null = New-Item -ItemType Directory -Path $Destination -Force
    foreach ($file in $files) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $Destination -Force
    }
    $images = Join-Path $PSScriptRoot 'docs/images'
    if (Test-Path -LiteralPath $images -PathType Container) {
        $targetImages = Join-Path $Destination 'docs/images'
        $null = New-Item -ItemType Directory -Path $targetImages -Force
        Copy-Item -Path (Join-Path $images '*') -Destination $targetImages -Recurse -Force
    }
    Write-Host "Installed PSAutoFix $($module.Version) to $Destination"
}
