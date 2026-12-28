[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$NuGetApiKey = $env:NugetAPIKey,
    [string]$Repository = 'PSGallery'
)

$ErrorActionPreference = 'Stop'
$module = Test-ModuleManifest -Path (Join-Path $PSScriptRoot 'PSAutoFix.psd1')
$files = @('PSAutoFix.psd1', 'PSAutoFix.psm1', 'auto-fix.md', 'README.md', 'CHANGELOG.md', 'LICENSE')
foreach ($file in $files) {
    if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) {
        throw "Required module file is missing: $file"
    }
}
if ($PSCmdlet.ShouldProcess($Repository, "Publish PSAutoFix $($module.Version)")) {
    if ([string]::IsNullOrWhiteSpace($NuGetApiKey)) {
        throw 'Set NugetAPIKey or pass -NuGetApiKey.'
    }
    $staging = Join-Path ([IO.Path]::GetTempPath()) ("PSAutoFix-publish-" + [guid]::NewGuid())
    try {
        $modulePath = Join-Path $staging 'PSAutoFix'
        $null = New-Item -ItemType Directory -Path $modulePath -Force
        foreach ($file in $files) {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $modulePath
        }
        $images = Join-Path $PSScriptRoot 'docs/images'
        if (Test-Path -LiteralPath $images -PathType Container) {
            $null = New-Item -ItemType Directory -Path (Join-Path $modulePath 'docs') -Force
            Copy-Item -LiteralPath $images -Destination (Join-Path $modulePath 'docs') -Recurse
        }
        Publish-Module -Path $modulePath -Repository $Repository -NuGetApiKey $NuGetApiKey -ErrorAction Stop
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    }
}
