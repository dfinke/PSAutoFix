@{
    RootModule = 'PSAutoFix.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'a114af68-74df-40dd-b943-ec294995bf2d'
    Author = 'Doug Finke'
    Description = 'Turn PowerShell errors into AI-suggested commands you can run, edit, copy, or dismiss right at the prompt.'
    PowerShellVersion = '7.2'
    CompatiblePSEditions = @('Core')
    RequiredModules = @(
        @{ ModuleName = 'PSAISuite'; ModuleVersion = '0.14.0' }
        @{ ModuleName = 'PSReadLine'; ModuleVersion = '2.2.0' }
        'Microsoft.PowerShell.Management'
        'Microsoft.PowerShell.Utility'
    )
    FunctionsToExport = @('Start-PSAutoFix', 'Stop-PSAutoFix')
    CmdletsToExport = @()
    AliasesToExport = @()
    VariablesToExport = @()
    FileList = @('PSAutoFix.psd1', 'PSAutoFix.psm1', 'auto-fix.md', 'README.md', 'CHANGELOG.md', 'LICENSE')
    PrivateData = @{
        PSData = @{
            ExternalModuleDependencies = @('Microsoft.PowerShell.Management', 'Microsoft.PowerShell.Utility')
            Tags = @('PowerShell', 'AI', 'PSAISuite', 'PSReadLine', 'Troubleshooting')
            LicenseUri = 'https://github.com/dfinke/PSAutoFix/blob/main/LICENSE'
            ProjectUri = 'https://github.com/dfinke/PSAutoFix'
            ReleaseNotes = 'https://github.com/dfinke/PSAutoFix/blob/main/CHANGELOG.md'
        }
    }
}
